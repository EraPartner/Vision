import Foundation
import VisionNativeCore

/// A `tags` row (`tagRowSchema` of `database/rows/catalog.ts`).
struct TagRow: Equatable, Sendable {
    let id: TagID
    let slug: String
    let color: String?
    let isActive: Bool
    let createdAt: Instant
    let updatedAt: Instant

    init(_ row: SQLRow) throws {
        id = TagID(rawValue: try row.integerId("id"))
        slug = try row.text("slug")
        color = try row.optionalText("color")
        isActive = try row.bool("is_active")
        createdAt = try row.instant("created_at")
        updatedAt = try row.instant("updated_at")
    }

    /// The row as the screens hold it.
    var screenValue: OpenAPI.Tag {
        OpenAPI.Tag(id: id, slug: slug, color: color, isActive: isActive, createdAt: createdAt, updatedAt: updatedAt)
    }

    /// The row as `res.json` writes it.
    var json: [String: JSONValue] {
        [
            "id": .int(id.rawValue), "slug": .string(slug), "color": color.map(JSONValue.string) ?? .null,
            "is_active": .bool(isActive), "created_at": .string(createdAt.text), "updated_at": .string(updatedAt.text),
        ]
    }
}

/// `routes/tags.ts`, `services/tagService.ts` and `repositories/tagRepository.ts` for the
/// operations the app calls: the list and create-or-reactivate. `updateTag` and `deleteTag`
/// are not in the generated client, so they stay on Bun.
///
/// Bun keeps no in-memory cache over `tags` (ADR-270 decision 4). The filtered transaction
/// count cache (2 s) joins tags but is not cleared by the TypeScript tag writes either.
enum TagsArea {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetTags.self) { request in
            let active = QueryInput.activeOrAll(request.query("active"))
            let page = PageParams.optional(
                limit: request.query("limit"), offset: request.query("offset"), maxLimit: 1000)
            return try await database.run { session in
                try TagsArea.list(session, active: active, page: page)
            }
        }
        backend.serve(OpenAPIOperations.CreateTag.self) { request in
            let body = try TagsArea.createBody(request.body)
            return try await database.run { session in
                try TagsArea.create(session, body)
            }
        }
    }

    // MARK: - The typed core (ADR-275)

    /// The create-or-reactivate outcome as typed values: the tag as the screens hold it, and
    /// whether it was created or reactivated (an inactive tag that came back).
    struct TagCreateResult: Equatable, Sendable {
        let tag: TagRow
        let created: Bool
        let reactivated: Bool
        /// The inactive tag's transaction references, reported when it reactivates.
        let junctionCount: Int
    }

    /// The active tags, in the list's order (the picker's `useTags({ is_active: true })`).
    static func activeTags(_ session: BackendSession) throws -> [TagRow] {
        try session.rows("SELECT * FROM tags WHERE is_active = 1 ORDER BY slug").map(TagRow.init)
    }

    /// `createOrReactivate` as the typed core (ADR-275): the screens' create, without the
    /// envelope. `DomainError.validation` for a slug that normalizes to nothing.
    static func createTag(_ session: BackendSession, slug: String, color: String?) throws -> TagCreateResult {
        let normalized = slugify(slug)
        if normalized.isEmpty {
            throw DomainError.validation("slug is empty after normalization")
        }

        let preexisting = try session.row("SELECT * FROM tags WHERE slug = ?", [.text(normalized)]).map(TagRow.init)
        let wasInactive = preexisting.map { !$0.isActive } ?? false
        var junctionCount = 0
        if let preexisting, wasInactive {
            let count = try session.row(
                "SELECT CAST(COUNT(*) AS TEXT) AS count FROM transaction_tags WHERE tag_id = ?",
                [.integer(Int64(preexisting.id.rawValue))])
            junctionCount = try countValue(count, "tag reference count")
        }

        // `findOrCreateBySlug`: SQLite has no `xmax`, so the existence read runs first, in
        // the same transaction as the upsert.
        let (tag, existed) = try session.transaction { () throws -> (TagRow, Bool) in
            let existing = try session.row("SELECT * FROM tags WHERE slug = ?", [.text(normalized)])
            guard
                let row = try session.row(
                    """
                    INSERT INTO tags (slug, color) VALUES (?, ?) ON CONFLICT (slug) DO UPDATE SET is_active = 1, \
                    color = COALESCE(tags.color, EXCLUDED.color), updated_at = now() RETURNING *
                    """,
                    [.text(normalized), color.map(SQLValue.text) ?? .null])
            else { throw SQLRowDecodingError(column: "tags", problem: "the tag upsert returned no row") }
            return (try TagRow(row), existing != nil)
        }

        // `reactivated` is true only when an inactive tag came back; an already active tag is
        // neither created nor reactivated (Astra report 1, finding 67).
        return TagCreateResult(
            tag: tag, created: !existed, reactivated: existed && wasInactive, junctionCount: junctionCount)
    }

    // MARK: - GET /api/tags

    static func list(_ session: BackendSession, active: Bool?, page: PageParams?) throws -> Answer<OpenAPI.TagList> {
        var filter = ""
        var arguments: [SQLValue] = []
        if let active {
            filter = " WHERE is_active = ?"
            arguments.append(.integer(active ? 1 : 0))
        }
        var pageClause = ""
        var pageArguments: [SQLValue] = []
        if let page {
            pageClause = " LIMIT ? OFFSET ?"
            pageArguments = [page.limit.sqlValue, page.offset.sqlValue]
        }
        let items = try session.rows("SELECT * FROM tags\(filter) ORDER BY slug\(pageClause)", arguments + pageArguments)
            .map(TagRow.init)
        let total: Int
        if page == nil {
            total = items.count
        } else {
            let count = try session.row("SELECT CAST(COUNT(*) AS TEXT) AS count FROM tags\(filter)", arguments)
            total = try countValue(count, "tag count")
        }
        return Answer(
            OpenAPI.TagList(
                total: total, limit: try page?.limit.screenValue(), offset: try page?.offset.screenValue(),
                items: items.map(\.screenValue)),
            omitting: ["limit", "offset"], links: true)
    }

    // MARK: - POST /api/tags

    /// `createBody` of the route, then the service's slug rules, into the generated type.
    static func createBody(_ data: Data?) throws -> OpenAPI.TagCreate {
        var issues = InputIssues()
        let object = ObjectInput.parse(try RequestBody.parse(data), issues: &issues)
        let slug = object?.optionalString("slug", issues: &issues)
        let color = object?.nullableString("color", issues: &issues)
        try issues.check()
        guard let slug, !slug.isEmpty else { throw BackendHTTPError.validation("Missing required field: slug") }
        return OpenAPI.TagCreate(slug: slug, color: color)
    }

    /// `createOrReactivate` over the typed core (ADR-275): 201 for a new or a reactivated
    /// inactive tag, 200 for an active one that already existed.
    static func create(_ session: BackendSession, _ body: OpenAPI.TagCreate) throws -> HandlerResult {
        let result: TagCreateResult
        do {
            result = try TagsArea.createTag(session, slug: body.slug, color: body.color)
        } catch let domain as DomainError {
            throw BackendHTTPError(domain)
        }
        var data = result.tag.json
        data["reactivated"] = .bool(result.reactivated)
        if result.reactivated { data["reactivated_junction_count"] = .int(result.junctionCount) }
        data["created"] = .bool(result.created)
        data["links"] = .array([])
        return HandlerResult(status: result.created || result.reactivated ? 201 : 200, data: .object(data))
    }

    /// `parseInt(row.count, 10)` of a `CAST(COUNT(*) AS TEXT)` row.
    static func countValue(_ row: SQLRow?, _ what: String) throws -> Int {
        guard let row else { throw SQLRowDecodingError(column: "count", problem: "no \(what) row") }
        guard let count = Int(try row.text("count")) else {
            throw SQLRowDecodingError(column: "count", problem: "\(what) is not an integer")
        }
        return count
    }
}
