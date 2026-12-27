import Foundation
import VisionNativeCore

/// A `categories` row (`categoryRowSchema` of `database/rows/catalog.ts`).
struct CategoryRow: Equatable, Sendable {
    let id: CategoryID
    let general: String
    let detail: String
    let description: String?
    let isActive: Bool
    let createdAt: Instant?
    let updatedAt: Instant
    let parentId: CategoryID?
    let name: String
    let hierarchyOnly: Bool
    let legacyCompatible: Bool
    let pathName: String

    init(_ row: SQLRow) throws {
        id = CategoryID(rawValue: try row.integerId("id"))
        general = try row.text("general")
        detail = try row.text("detail")
        description = try row.optionalText("description")
        isActive = try row.bool("is_active")
        if try row.optionalText("created_at") != nil {
            createdAt = try row.instant("created_at")
        } else {
            createdAt = nil
        }
        updatedAt = try row.instant("updated_at")
        parentId = try CategoryRow.optionalId(row, "parent_id")
        name = try row.text("name")
        hierarchyOnly = try row.bool("hierarchy_only")
        legacyCompatible = try row.bool("legacy_compatible")
        pathName = try row.text("path_name")
    }

    static func optionalId(_ row: SQLRow, _ column: String) throws -> CategoryID? {
        guard try row.optionalInt64(column) != nil else { return nil }
        return CategoryID(rawValue: try row.integerId(column))
    }

    /// The row as the screens hold it.
    var screenValue: OpenAPI.Category {
        OpenAPI.Category(
            id: id, general: general, detail: detail, description: description, isActive: isActive, createdAt: createdAt,
            updatedAt: updatedAt, links: [])
    }

    /// `enrichCategory`: the row as `res.json` writes it, plus `category_name`.
    var json: [String: JSONValue] {
        [
            "id": .int(id.rawValue), "general": .string(general), "detail": .string(detail),
            "description": description.map(JSONValue.string) ?? .null, "is_active": .bool(isActive),
            "created_at": createdAt.map { JSONValue.string($0.text) } ?? .null,
            "updated_at": .string(updatedAt.text), "parent_id": parentId.map { JSONValue.int($0.rawValue) } ?? .null,
            "name": .string(name), "hierarchy_only": .bool(hierarchyOnly),
            "legacy_compatible": .bool(legacyCompatible), "path_name": .string(pathName),
            "category_name": .string(pathName),
        ]
    }
}

/// A `CategoryNode` of `categoryHierarchyRepository.ts`: a row joined to `category_paths`.
struct CategoryNode: Equatable, Sendable {
    /// `NODE_SELECT`.
    static let select = """
        SELECT c.id, c.name, c.parent_id, p.ids, p.names, p.path_name, p.depth,
               c.description, c.is_active, c.hierarchy_only, c.legacy_compatible
          FROM categories c
          JOIN category_paths p ON p.id = c.id
        """

    let id: CategoryID
    let name: String
    let parentId: CategoryID?
    let pathIds: [CategoryID]
    let path: [String]
    let pathName: String
    let depth: Int
    let description: String?
    let isActive: Bool
    let hierarchyOnly: Bool
    let legacyCompatible: Bool

    init(_ row: SQLRow) throws {
        id = CategoryID(rawValue: try row.integerId("id"))
        name = try row.text("name")
        parentId = try CategoryRow.optionalId(row, "parent_id")
        let ids = try row.text("ids")
        let names = try row.text("names")
        guard case .array(let idValues)? = WireValue.parse(ids), case .array(let nameValues)? = WireValue.parse(names)
        else { throw SQLRowDecodingError(column: "ids", problem: "the category path is not a JSON array") }
        pathIds = try idValues.map { value in
            guard case .number(let number) = value, let id = Int(exactly: number) else {
                throw SQLRowDecodingError(column: "ids", problem: "has a non-integer id")
            }
            return CategoryID(rawValue: id)
        }
        path = try nameValues.map { value in
            guard let text = value.stringValue else {
                throw SQLRowDecodingError(column: "names", problem: "has a non-string name")
            }
            return text
        }
        pathName = try row.text("path_name")
        depth = try row.integerId("depth")
        description = try row.optionalText("description")
        isActive = try row.bool("is_active")
        hierarchyOnly = try row.bool("hierarchy_only")
        legacyCompatible = try row.bool("legacy_compatible")
    }

    /// The node as the screens hold it.
    var screenValue: OpenAPI.CategoryNode {
        OpenAPI.CategoryNode(
            id: id, name: name, parentId: parentId, pathIds: pathIds, path: path, categoryName: pathName, depth: depth,
            description: description, isActive: isActive, hierarchyOnly: hierarchyOnly, legacyCompatible: legacyCompatible)
    }

    /// `compareNamePaths`: PostgreSQL's text[] order in the C collation, code point by code
    /// point, a shorter prefix first.
    static func comparePaths(_ a: [String], _ b: [String]) -> Int {
        for (x, y) in zip(a, b) where x != y {
            let xs = Array(x.unicodeScalars)
            let ys = Array(y.unicodeScalars)
            for (p, q) in zip(xs, ys) where p != q { return Int(p.value) - Int(q.value) }
            return xs.count - ys.count
        }
        return a.count - b.count
    }
}

/// `routes/categories.ts`, `repositories/categoryHierarchyRepository.ts` and
/// `repositories/categoryRepository.ts` for the operations the app calls: the hierarchy tree,
/// its create, update, delete and merge, and the legacy list and create-or-get. The single
/// category reads and writes by id and the recipient assignment are not in the generated
/// client, so they stay on Bun.
///
/// The hierarchy writes call `scheduleRefresh()`, which refills the dashboard aggregate tables
/// (`MaterializedViewRefresher`). The `/api/info` caches it clears re-validate on
/// `PRAGMA data_version` (ADR-270 decision 4).
enum CategoriesArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, views: MaterializedViewRefresher
    ) {
        backend.serve(OpenAPIOperations.GetCategoryTree.self) { _ in
            try await database.run { session in try CategoriesArea.tree(session) }
        }
        backend.serve(OpenAPIOperations.CreateCategoryNode.self) { request in
            let parsed = try CategoriesArea.parse(nodeCreateSchema, try RequestBody.parseWire(request.body))
            let input = try CategoriesArea.nodeCreateBody(parsed)
            let result = try await database.run { session in try CategoriesArea.createNode(session, input) }
            views.schedule()
            return result
        }
        backend.serve(OpenAPIOperations.UpdateCategoryNode.self) { request in
            let (id, raw) = try CategoriesArea.pathId(request)
            let parsed = try CategoriesArea.parse(nodeUpdateSchema, try RequestBody.parseWire(request.body))
            let input = try CategoriesArea.nodeUpdateBody(parsed)
            let result = try await database.run { session in
                try CategoriesArea.updateNode(session, id: id, segment: raw, input)
            }
            views.schedule()
            return result
        }
        backend.serve(OpenAPIOperations.DeleteCategoryNode.self) { request in
            let (id, raw) = try CategoriesArea.pathId(request)
            let result = try await database.run { session in
                try CategoriesArea.deleteNode(session, id: id, segment: raw)
            }
            views.schedule()
            return result
        }
        backend.serve(OpenAPIOperations.MergeCategoryNode.self) { request in
            let (source, _) = try CategoriesArea.pathId(request)
            let input = try CategoriesArea.parse(nodeMergeSchema, try RequestBody.parseWire(request.body))
            let target = try CategoriesArea.categoryId(input["targetId"])
            if source == target { throw BackendHTTPError.validation("Source and target must differ") }
            let result = try await database.run { session in
                try CategoriesArea.mergeNodes(session, source: source, target: target)
            }
            views.schedule()
            return result
        }
        backend.serve(OpenAPIOperations.GetCategories.self) { request in
            let filters = try CategoriesArea.listFilters(request)
            return try await database.run { session in try CategoriesArea.list(session, filters) }
        }
        backend.serve(OpenAPIOperations.CreateCategory.self) { request in
            let input = try CategoriesArea.legacyCreateBody(try RequestBody.parseWire(request.body))
            return try await database.run { session in try CategoriesArea.createOrGet(session, input) }
        }
    }

    // MARK: - Request input

    /// `z.number().int().positive().pipe(CategoryIdSchema)`.
    static let categoryIdField = ValidationSchema.checked(
        .number,
        [
            .int,
            ValidationCheck(when: nil) { value in
                guard case .number(let number)? = value, !(number > 0) else { return [] }
                return [ValidationIssue(message: "Too small: expected number to be >0", continues: true)]
            },
        ])

    /// `z.string().trim().min(1).max(100)`: the trim overwrites before the length checks.
    static let nameField = ValidationSchema.checked(
        ValidationSchema.transform(.string) { value, _ in value?.stringValue.map { .string(TextWhitespace.trim($0)) } ?? value },
        [.minLength(1), .maxLength(100)])

    static let descriptionField = ValidationSchema.string(max: 500).nullable.optional

    static let nodeCreateSchema = ValidationSchema.strictObject([
        ("name", nameField), ("parentId", categoryIdField.nullable.optional), ("description", descriptionField),
    ])

    static let nodeUpdateSchema = ValidationSchema.strictObject([
        ("name", nameField.optional), ("parentId", categoryIdField.nullable.optional),
        ("description", descriptionField), ("is_active", ValidationSchema.boolean.optional),
    ])

    static let nodeMergeSchema = ValidationSchema.strictObject([("targetId", categoryIdField)])

    /// `parseInput`: the parsed object, or the 400 of its issues.
    static func parse(_ schema: ValidationSchema, _ body: WireValue?) throws -> WireObject {
        switch schema.parse(body) {
        case .failure(let failure): throw BackendHTTPError.validation(failure.message)
        case .success(let output): return output?.objectValue ?? WireObject()
        }
    }

    /// `validateIdParam` then `assertEntityIdParam`: the id and the raw segment the 404
    /// messages repeat.
    static func pathId(_ request: InProcessRequest) throws -> (CategoryID, String) {
        guard let raw = request.pathParameters["id"], let id = RequestID.valid(.string(raw)) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        return (CategoryID(rawValue: Int(id)), raw)
    }

    /// A parsed `categoryIdField`.
    static func categoryId(_ value: WireValue?) throws -> CategoryID {
        guard case .number(let number)? = value, let id = Int(exactly: number) else {
            throw BackendHTTPError.validation("targetId: Invalid input: expected number, received undefined")
        }
        return CategoryID(rawValue: id)
    }

    /// A parsed nullable id: absent (nil), null (`.some(nil)`), or the id.
    static func optionalCategoryId(_ value: WireValue?) throws -> CategoryID?? {
        guard let value else { return nil }
        if value == .null { return .some(nil) }
        return .some(try categoryId(value))
    }

    /// A parsed nullable string: absent (nil), null (`.some(nil)`), or the text.
    static func optionalText(_ value: WireValue?) -> String?? {
        guard let value else { return nil }
        return .some(value.stringValue)
    }

    // MARK: - Hierarchy

    static func conflict(_ message: String) -> BackendHTTPError {
        BackendHTTPError(
            status: 409, code: "CONFLICT", message: message,
            details: .object(["reason": .string("CATEGORY_HIERARCHY_CONFLICT")]))
    }

    static func readNode(_ session: BackendSession, _ id: CategoryID) throws -> CategoryNode? {
        try session.row("\(CategoryNode.select) WHERE c.id = ?", [id.sqlValue]).map(CategoryNode.init)
    }

    /// `listCategoryNodes`: sorted by name path, then id.
    static func tree(_ session: BackendSession) throws -> Answer<OpenAPI.CategoryTreeEnvelope.Data> {
        let nodes = try session.rows(CategoryNode.select).map(CategoryNode.init).sorted { a, b in
            let byPath = CategoryNode.comparePaths(a.path, b.path)
            return byPath != 0 ? byPath < 0 : a.id.rawValue < b.id.rawValue
        }
        return Answer(.init(items: nodes.map(\.screenValue), total: nodes.count))
    }

    static func requireActiveParent(_ session: BackendSession, _ parent: CategoryID) throws {
        guard let row = try session.row("SELECT id, is_active FROM categories WHERE id = ?", [parent.sqlValue]) else {
            throw BackendHTTPError.validation("Parent category does not exist")
        }
        if !(try row.bool("is_active")) {
            throw BackendHTTPError.validation("An inactive category cannot be a parent")
        }
    }

    static func upsertRootAlias(_ session: BackendSession, _ general: String, _ target: CategoryID) throws {
        _ = try session.rows(
            """
            INSERT INTO category_root_aliases (general, target_category_id) VALUES (?, ?)
            ON CONFLICT (general) DO UPDATE SET target_category_id = excluded.target_category_id
            """, [.text(general), target.sqlValue])
    }

    /// The hierarchy name rule after the schema: upper case, 1 to 100 UTF-16 units.
    static func normalizedName(_ name: String) throws -> String {
        let normalized = TextWhitespace.trim(name).uppercased()
        if normalized.isEmpty || normalized.utf16.count > 100 {
            throw BackendHTTPError.validation("Category name must contain 1 to 100 characters")
        }
        return normalized
    }

    /// The SQLSTATE of a database error is `code`.
    static func isCode(_ error: any Error, _ codes: String...) -> Bool {
        guard let found = (error as? DatabaseError)?.code else { return false }
        return codes.contains(found)
    }

    /// `createCategoryNode`: 201 with the new node.
    /// The validated node-create body as the generated request type (`CategoryNodeCreate`).
    static func nodeCreateBody(_ input: WireObject) throws -> OpenAPI.CategoryNodeCreate {
        OpenAPI.CategoryNodeCreate(
            name: input["name"]?.stringValue ?? "",
            parentId: (try optionalCategoryId(input["parentId"])) ?? nil,
            description: optionalText(input["description"]) ?? nil)
    }

    /// The validated node-update body as the generated request type (`CategoryNodeUpdate`):
    /// an explicit `null` parent or description is a clear, an absent one is no change.
    static func nodeUpdateBody(_ input: WireObject) throws -> OpenAPI.CategoryNodeUpdate {
        let parent = try optionalCategoryId(input["parentId"])
        let description = optionalText(input["description"])
        var isActive: Bool?
        if case .bool(let flag)? = input["is_active"] { isActive = flag }
        return OpenAPI.CategoryNodeUpdate(
            name: input["name"]?.stringValue,
            parentId: parent.map { $0.map(Nullable.value) ?? .null } ?? .absent,
            description: description.map { $0.map(Nullable.value) ?? .null } ?? .absent,
            isActive: isActive)
    }

    static func createNode(_ session: BackendSession, _ input: OpenAPI.CategoryNodeCreate) throws
        -> Answer<OpenAPI.CategoryNode?>
    {
        let normalized = try normalizedName(input.name)
        let parent = input.parentId
        let description = input.description
        let node = try session.transaction { () throws -> CategoryNode? in
            if let parent {
                try requireActiveParent(session, parent)
            } else if try session.row(
                "SELECT 1 AS reserved FROM category_root_aliases WHERE general = ? LIMIT 1", [.text(normalized)]) != nil
            {
                throw conflict("This root name is reserved by a legacy category redirect")
            }
            // The row's `general` embeds its id, so the next AUTOINCREMENT value is drawn first;
            // the transaction holds the write lock.
            guard
                let next = try session.row(
                    """
                    SELECT max(
                             COALESCE((SELECT seq FROM sqlite_sequence WHERE name = 'categories'), 0),
                             COALESCE((SELECT max(id) FROM categories), 0)
                           ) + 1 AS id
                    """)
            else { throw SQLRowDecodingError(column: "id", problem: "no category next id") }
            let id = CategoryID(rawValue: try next.integerId("id"))
            do {
                _ = try session.rows(
                    """
                    INSERT INTO categories (id, general, detail, name, parent_id, description, hierarchy_only,
                      legacy_compatible) VALUES (?, ?, ?, ?, ?, ?, 0, 0)
                    """,
                    [
                        id.sqlValue, .text("__HIERARCHY_\(id.rawValue)"), .text(normalized), .text(normalized),
                        parent?.sqlValue ?? .null, description.map(SQLValue.text) ?? .null,
                    ])
            } catch let error where isCode(error, "23505") {
                throw conflict("A category with this name already exists under the parent")
            }
            return try readNode(session, id)
        }
        return Answer(status: 201, node?.screenValue)
    }

    /// `updateCategoryNode`: 404 when absent, else the changed node.
    static func updateNode(
        _ session: BackendSession, id: CategoryID, segment: String, _ input: OpenAPI.CategoryNodeUpdate
    ) throws -> Answer<OpenAPI.CategoryNode> {
        let name = input.name
        let parentPatch = input.parentId
        let descriptionPatch = input.description
        let isActive = input.isActive
        let node = try session.transaction { () throws -> CategoryNode? in
            guard let existing = try session.row("SELECT * FROM categories WHERE id = ?", [id.sqlValue]).map(CategoryRow.init)
            else { return nil }
            if let name {
                let trimmed = TextWhitespace.trim(name)
                if trimmed.isEmpty || trimmed.utf16.count > 100 {
                    throw BackendHTTPError.validation("Category name must contain 1 to 100 characters")
                }
            }
            let nextParent: CategoryID?
            switch parentPatch {
            case .value(let parent): nextParent = parent
            case .null: nextParent = nil
            case .absent: nextParent = existing.parentId
            }
            let nextName = name.map { TextWhitespace.trim($0).uppercased() } ?? existing.name
            // An unchanged parent may be inactive, unless the category becomes active under it
            // (A18-5).
            if let nextParent, nextParent != existing.parentId || (isActive == true && !existing.isActive) {
                try requireActiveParent(session, nextParent)
            }
            // A root may not take a name another root's legacy redirect holds, or later legacy
            // creations would land under it (Astra report 1, finding 52).
            if nextParent == nil, nextName != existing.name,
                try session.row(
                    "SELECT 1 AS reserved FROM category_root_aliases WHERE general = ? AND target_category_id <> ? LIMIT 1",
                    [.text(nextName), id.sqlValue]) != nil
            {
                throw conflict("This root name is reserved by a legacy category redirect")
            }
            if isActive == false,
                try session.row(
                    "SELECT id FROM categories WHERE parent_id = ? AND is_active = 1 LIMIT 1", [id.sqlValue]) != nil
            {
                throw conflict("Deactivate or move active children before deactivating a parent")
            }
            let description: String?
            switch descriptionPatch {
            case .value(let text): description = text
            case .null: description = nil
            case .absent: description = existing.description
            }
            do {
                _ = try session.rows(
                    """
                    UPDATE categories SET name = ?, parent_id = ?, description = ?, is_active = ?, updated_at = now()
                     WHERE id = ?
                    """,
                    [
                        .text(nextName), nextParent?.sqlValue ?? .null, description.map(SQLValue.text) ?? .null,
                        .integer((isActive ?? existing.isActive) ? 1 : 0), id.sqlValue,
                    ])
            } catch let error where isCode(error, "23505") {
                throw conflict("A category with this name already exists under the parent")
            } catch let error where isCode(error, "23514") {
                throw conflict("A category cannot be moved below itself or a descendant")
            }
            if existing.hierarchyOnly {
                if existing.parentId == nil, nextName != existing.name || nextParent != nil {
                    try upsertRootAlias(session, existing.name, id)
                }
                if nextParent == nil, nextName == existing.general {
                    _ = try session.rows(
                        "DELETE FROM category_root_aliases WHERE general = ? AND target_category_id = ?",
                        [.text(existing.general), id.sqlValue])
                } else {
                    try upsertRootAlias(session, existing.general, id)
                }
            }
            return try readNode(session, id)
        }
        guard let node else { throw BackendHTTPError.notFound("Category \(segment) not found") }
        return Answer(node.screenValue)
    }

    /// `deleteCategoryNode`: 204, 404 when absent, 409 with children or references.
    static func deleteNode(_ session: BackendSession, id: CategoryID, segment: String) throws -> HandlerResult {
        let deleted = try session.transaction { () throws -> Bool in
            guard try session.row("SELECT id FROM categories WHERE id = ?", [id.sqlValue]) != nil else { return false }
            if try session.row("SELECT id FROM categories WHERE parent_id = ? LIMIT 1", [id.sqlValue]) != nil {
                throw conflict("Move or delete children before deleting their parent")
            }
            do {
                _ = try session.rows("DELETE FROM categories WHERE id = ?", [id.sqlValue])
            } catch let error where isCode(error, "23503", "23001") {
                throw conflict("Category is still referenced or has legacy merge redirects")
            }
            try repointSettings(session, from: id, to: nil)
            return true
        }
        guard deleted else { throw BackendHTTPError.notFound("Category \(segment) not found") }
        return .noContent
    }

    /// `^[a-z_][a-z0-9_]*$`.
    static func isPlainIdentifier(_ text: String) -> Bool {
        guard let first = text.utf8.first, first == 95 || (97...122).contains(first) else { return false }
        return text.utf8.allSatisfy { $0 == 95 || (97...122).contains($0) || (48...57).contains($0) }
    }

    /// `mergeCategoryNodes`: move every child and direct reference of the source to the target,
    /// keep the redirects, delete the source, and answer the target node.
    static func mergeNodes(_ session: BackendSession, source sourceId: CategoryID, target targetId: CategoryID) throws
        -> Answer<OpenAPI.CategoryNode>
    {
        let node = try session.transaction { () throws -> CategoryNode? in
            let nodes = try session.rows(
                """
                SELECT id, is_active, general, detail, legacy_compatible, hierarchy_only FROM categories
                 WHERE id IN (?, ?) ORDER BY id
                """, [sourceId.sqlValue, targetId.sqlValue])
            guard nodes.count == 2 else { return nil }
            var sourceRow: SQLRow?
            var targetActive = false
            for row in nodes {
                let id = CategoryID(rawValue: try row.integerId("id"))
                if id == targetId { targetActive = try row.bool("is_active") }
                if id == sourceId { sourceRow = row }
            }
            if !targetActive { throw BackendHTTPError.validation("Merge target must be active") }
            guard let sourceRow else {
                throw SQLRowDecodingError(column: "id", problem: "merge source category is missing")
            }
            if try session.row(
                "SELECT 1 AS found FROM category_ancestors WHERE category_id = ? AND ancestor_id = ? LIMIT 1",
                [targetId.sqlValue, sourceId.sqlValue]) != nil
            {
                throw BackendHTTPError.validation("Merge target cannot be inside the source subtree")
            }
            if let twin = try session.row(
                """
                SELECT child.name FROM categories child
                  JOIN categories kept ON kept.parent_id = ? AND kept.name = child.name
                 WHERE child.parent_id = ? ORDER BY child.name LIMIT 1
                """, [targetId.sqlValue, sourceId.sqlValue])?.text("name")
            {
                throw conflict(
                    "The target already has a subcategory named \(twin). Rename or merge one of the two first.")
            }
            do {
                // What both categories have once stays once: a dismissed overspend notice of a
                // month and the place in a saved chart. Swift only: Bun refuses the merge.
                for (table, owner) in [("insight_dismissals", "month_start"), ("saved_chart_categories", "saved_chart_id")] {
                    try session.write(
                        """
                        DELETE FROM \(table) WHERE category_id = ?
                           AND \(owner) IN (SELECT \(owner) FROM \(table) WHERE category_id = ?)
                        """, [sourceId.sqlValue, targetId.sqlValue])
                }
                _ = try session.rows(
                    "UPDATE categories SET parent_id = ?, updated_at = now() WHERE parent_id = ?", [targetId.sqlValue, sourceId.sqlValue])
                // Every single-column foreign key that references categories, from the schema.
                let references = try session.rows(
                    """
                    SELECT m.name AS table_name, fk."from" AS column_name
                      FROM sqlite_schema m
                      JOIN pragma_foreign_key_list(m.name) fk
                     WHERE m.type = 'table'
                       AND fk."table" = 'categories'
                       AND m.name <> 'categories'
                       AND m.name NOT IN ('category_merge_aliases', 'category_root_aliases')
                       AND (SELECT count(*) FROM pragma_foreign_key_list(m.name) part
                             WHERE part.id = fk.id) = 1
                     ORDER BY m.name, fk."from"
                    """)
                for reference in references {
                    let table = try reference.text("table_name")
                    let column = try reference.text("column_name")
                    guard isPlainIdentifier(table), isPlainIdentifier(column) else {
                        throw conflict("Unsupported category reference identifier")
                    }
                    _ = try session.rows(
                        "UPDATE \"\(table)\" SET \"\(column)\"=? WHERE \"\(column)\"=?",
                        [targetId.sqlValue, sourceId.sqlValue])
                }
                // Redirects through chains such as A -> B -> C stay on the final target.
                _ = try session.rows(
                    "UPDATE category_merge_aliases SET target_category_id = ? WHERE target_category_id = ?",
                    [targetId.sqlValue, sourceId.sqlValue])
                _ = try session.rows(
                    "UPDATE category_root_aliases SET target_category_id = ? WHERE target_category_id = ?",
                    [targetId.sqlValue, sourceId.sqlValue])
                if try sourceRow.bool("legacy_compatible") {
                    _ = try session.rows(
                        """
                        INSERT INTO category_merge_aliases (general, detail, target_category_id) VALUES (?, ?, ?)
                        ON CONFLICT (general, detail) DO UPDATE SET target_category_id = excluded.target_category_id
                        """,
                        [.text(try sourceRow.text("general")), .text(try sourceRow.text("detail")), targetId.sqlValue])
                }
                if try sourceRow.bool("hierarchy_only") {
                    try upsertRootAlias(session, try sourceRow.text("general"), targetId)
                }
                try repointSettings(session, from: sourceId, to: targetId)
                _ = try session.rows("DELETE FROM categories WHERE id = ?", [sourceId.sqlValue])
            } catch let error where isCode(error, "23505") {
                throw conflict(
                    "Merge would duplicate a category membership or sibling name; resolve the conflict first")
            }
            return try readNode(session, targetId)
        }
        guard let node else { throw BackendHTTPError.notFound("Source or target category not found") }
        return Answer(node.screenValue)
    }

    /// The settings that hold category ids: the excluded categories, the income categories of the
    /// tax profiles and the cash categories of portfolio imports. No foreign key reaches them.
    static let categorySettingKeys = [
        "dashboard_settings", cashCategoriesKey, "belgian_tax_household_v2",
        "belgian_tax_household_snapshots_v2", "belgian_tax_profile", "belgian_tax_profile_snapshots_v1",
    ]
    private static let cashCategoriesKey = "brokerage_cash_category_ids"
    private static let categoryLists: Set<String> = ["excludedCategoryIds", "taxIncomeCategoryIds"]

    /// Replaces a category that is merged away in those settings by its target, or removes one
    /// that is deleted. Swift only.
    static func repointSettings(_ session: BackendSession, from source: CategoryID, to target: CategoryID?) throws {
        let rows = try session.rows(
            "SELECT key, value FROM user_settings WHERE key IN (SELECT value FROM json_each(?))",
            [.text(WireValue.array(categorySettingKeys.map(WireValue.string)).jsonText)])
        for row in rows {
            let key = try row.text("key")
            let value = SettingsArea.revive(key: key, try SettingsArea.stored(row))
            let new = target.map { WireValue.number(Double($0.rawValue)) }
            let next = key == cashCategoriesKey
                ? repointValues(value, from: source, to: new) : repointLists(value, from: source, to: new)
            guard next != value else { continue }
            try session.write(
                "UPDATE user_settings SET value = vision_jsonb(?), updated_at = now() WHERE key = ?",
                [.text(next.jsonText), .text(key)])
        }
    }

    /// `{ dividend, interest, fee, tax }`, each one category or null.
    private static func repointValues(_ value: WireValue, from source: CategoryID, to new: WireValue?) -> WireValue {
        guard case .object(var object) = value else { return value }
        for (name, id) in object.entries where id == .number(Double(source.rawValue)) { object[name] = new ?? .null }
        return .object(object)
    }

    /// The category lists of a settings value, at any depth: a snapshot setting holds one household per year.
    private static func repointLists(_ value: WireValue, from source: CategoryID, to new: WireValue?) -> WireValue {
        guard case .object(var object) = value else { return value }
        let old = WireValue.number(Double(source.rawValue))
        for (name, field) in object.entries {
            guard case .array(let ids) = field, categoryLists.contains(name) else {
                object[name] = repointLists(field, from: source, to: new)
                continue
            }
            var kept: [WireValue] = []
            for id in ids.compactMap({ $0 == old ? new : $0 }) where !kept.contains(id) { kept.append(id) }
            if ids.contains(old) { object[name] = .array(kept) }
        }
        return .object(object)
    }

    // MARK: - GET /api/categories

    struct ListFilters: Sendable {
        var general: String?
        var detail: String?
        var search: String?
        var active: Bool
        var page: PageParams?
    }

    /// `optionalQueryString`: a repeated key is refused.
    static func singleQuery(_ request: InProcessRequest, _ name: String) throws -> String? {
        let values = request.queryItems.filter { $0.name == name }
        if values.count > 1 { throw BackendHTTPError.validation("\(name) must be a single value") }
        return values.first.map { $0.value ?? "" }
    }

    static func listFilters(_ request: InProcessRequest) throws -> ListFilters {
        let active = request.query("active") ?? "true"
        let general = try singleQuery(request, "general")
        let detail = try singleQuery(request, "detail")
        let search = try singleQuery(request, "search")
        let page = PageParams.optional(limit: request.query("limit"), offset: request.query("offset"), maxLimit: 1000)
        // `search.slice(0, 200)`: UTF-16 units.
        let sliced = search.flatMap { $0.isEmpty ? nil : String(decoding: Array($0.utf16.prefix(200)), as: UTF16.self) }
        return ListFilters(
            general: general.flatMap { $0.isEmpty ? nil : $0 }, detail: detail.flatMap { $0.isEmpty ? nil : $0 },
            search: sliced, active: QueryInput.boolean(active, default: true), page: page)
    }

    /// `filterCategories`: legacy-compatible rows, `ilike` (ASCII case folding) on the texts.
    static func filterClause(_ filters: ListFilters) -> (String, [SQLValue]) {
        var clause = " WHERE legacy_compatible = 1"
        var arguments: [SQLValue] = []
        if filters.active { clause += " AND is_active = 1" }
        if let general = filters.general {
            clause += " AND ilike(general, ?)"
            arguments.append(.text("%\(general)%"))
        }
        if let detail = filters.detail {
            clause += " AND ilike(detail, ?)"
            arguments.append(.text("%\(detail)%"))
        }
        if let search = filters.search {
            clause += " AND (ilike(general, ?) OR ilike(detail, ?) OR ilike(path_name, ?) OR ilike(description, ?))"
            arguments += Array(repeating: .text("%\(search)%"), count: 4)
        }
        return (clause, arguments)
    }

    /// `categoryService.getAll` (and `getCount` when paginated), each item with `links`.
    static func list(_ session: BackendSession, _ filters: ListFilters) throws -> Answer<OpenAPI.CategoryList> {
        let (clause, arguments) = filterClause(filters)
        var pageClause = ""
        var pageArguments: [SQLValue] = []
        if let page = filters.page {
            pageClause = " LIMIT ? OFFSET ?"
            pageArguments = [page.limit.sqlValue, page.offset.sqlValue]
        }
        let rows = try session.rows(
            "SELECT * FROM categories\(clause) ORDER BY general, detail\(pageClause)", arguments + pageArguments
        ).map(CategoryRow.init)
        let total: Int
        if filters.page == nil {
            total = rows.count
        } else {
            guard let count = try session.row("SELECT count(*) AS count FROM categories\(clause)", arguments) else {
                throw SQLRowDecodingError(column: "count", problem: "no category count row")
            }
            total = Int(try count.int64("count"))
        }
        return Answer(
            value: OpenAPI.CategoryList(
                total: total, limit: try filters.page?.limit.screenValue(), offset: try filters.page?.offset.screenValue(),
                items: rows.map(\.screenValue), links: []),
            data: JSONValue.object(
                listBody(rows.map { JSONValue.object($0.json).linked() }, total: total, page: filters.page)
            ).linked())
    }

    // MARK: - POST /api/categories

    static let legacyCreateSchema = ValidationSchema.transform(
        .object(
            [
                ("general", ValidationSchema.string.optional), ("detail", ValidationSchema.string.optional),
                ("description", ValidationSchema.string.nullable.optional),
            ], .strip)
    ) { value, issues in
        let object = value?.objectValue
        let general = object?["general"]?.stringValue ?? ""
        let detail = object?["detail"]?.stringValue ?? ""
        if general.isEmpty || detail.isEmpty {
            issues.append(ValidationIssue(message: "Missing required fields: general, detail"))
            return nil
        }
        return value
    }

    /// `parseInput(legacyCreate, req.body ?? {})`, as the generated request type
    /// (`CategoryCreate`).
    static func legacyCreateBody(_ body: WireValue?) throws -> OpenAPI.CategoryCreate {
        let object = try parse(legacyCreateSchema, body ?? .object(WireObject()))
        return OpenAPI.CategoryCreate(
            general: object["general"]?.stringValue ?? "", detail: object["detail"]?.stringValue ?? "",
            description: object["description"]?.stringValue)
    }

    static func getById(_ session: BackendSession, _ id: CategoryID) throws -> CategoryRow? {
        try session.row("SELECT * FROM categories WHERE id = ?", [id.sqlValue]).map(CategoryRow.init)
    }

    /// The category at `general:detail` in the tree, as an SQL value: a category made or renamed
    /// on the Categories page has other `general` and `detail` texts, and a second row at its
    /// place is refused. The first level resolves as the insert trigger does, through the
    /// renamed roots.
    static func treeMatch(general: String, detail: String) -> String {
        """
        (SELECT node.id FROM categories node
          WHERE node.path_name = COALESCE(
                  (SELECT root.name FROM categories root WHERE root.parent_id IS NULL AND root.name = \(general)),
                  (SELECT target.path_name FROM category_root_aliases renamed
                     JOIN categories target ON target.id = renamed.target_category_id WHERE renamed.general = \(general)))
                || ':' || \(detail)
          ORDER BY node.is_active DESC, node.id LIMIT 1)
        """
    }

    /// The top-level category a text names, as an SQL value: by its name, else through the renamed
    /// roots.
    static func rootMatch(general: String) -> String {
        """
        COALESCE(
          (SELECT root.id FROM categories root WHERE root.parent_id IS NULL AND root.name = \(general)
            ORDER BY root.is_active DESC, root.id LIMIT 1),
          (SELECT renamed.target_category_id FROM category_root_aliases renamed WHERE renamed.general = \(general)))
        """
    }

    /// `categoryRepository.createOrGet`: a merge redirect, else the category at that place of the
    /// tree, else insert, else the existing row; 201 when created, else 200.
    static func createOrGet(_ session: BackendSession, _ input: OpenAPI.CategoryCreate) throws -> HandlerResult {
        let general = TextWhitespace.trim(input.general.uppercased())
        let detail = TextWhitespace.trim(input.detail.uppercased())
        let (category, created) = try session.transaction { () throws -> (CategoryRow?, Bool) in
            if let alias = try session.row(
                "SELECT target_category_id AS id FROM category_merge_aliases WHERE general = ? AND detail = ?",
                [.text(general), .text(detail)])
            {
                return (try getById(session, CategoryID(rawValue: try alias.integerId("id"))), false)
            }
            if let placed = try session.row(
                """
                SELECT \(treeMatch(general: "?1", detail: "?2")) AS id
                 WHERE NOT EXISTS (SELECT 1 FROM categories WHERE general = ?1 AND detail = ?2)
                """, [.text(general), .text(detail)])?.optionalInt64("id")
            {
                return (try getById(session, CategoryID(rawValue: Int(placed))), false)
            }
            if let inserted = try session.row(
                """
                INSERT INTO categories (general, detail, description, is_active) VALUES (?, ?, ?, 1)
                ON CONFLICT (general, detail) DO NOTHING RETURNING *
                """, [.text(general), .text(detail), input.description.map(SQLValue.text) ?? .null])
            {
                // An AFTER trigger fills the hierarchy path, so the row is read again.
                return (try getById(session, CategoryID(rawValue: try inserted.integerId("id"))), true)
            }
            let existing = try session.row(
                "SELECT * FROM categories WHERE general = ? AND detail = ?",
                [.text(general.uppercased()), .text(detail.uppercased())]
            ).map(CategoryRow.init)
            return (existing, false)
        }
        var data = category?.json ?? [:]
        data["created"] = .bool(created)
        data["links"] = .array([])
        return HandlerResult(status: created ? 201 : 200, data: .object(data))
    }
}

extension IntIdentifier {
    /// The id bound as an SQL integer.
    var sqlValue: SQLValue { .integer(Int64(rawValue)) }
}
