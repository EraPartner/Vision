import Foundation
import VisionNativeCore

/// A `watchlist` row (`watchlistRowSchema` of `database/rows/portfolio.ts`), with
/// `coerceNumericFields`' `Number` conversion of the two NUMERIC columns.
struct WatchlistRow: Sendable {
    let id: Int
    let name: String
    let symbol: String?
    let assetClass: String
    let targetPrice: String
    let currency: String
    let notes: String?
    let priceProviderId: String?  // lint:allow raw-id a provider name string, not an entity identifier
    let addedPrice: String?
    let createdAt: Instant
    let updatedAt: Instant

    init(_ row: SQLRow) throws {
        id = try row.integerId("id")
        name = try row.text("name")
        symbol = try row.optionalText("symbol")
        assetClass = try row.text("asset_class")
        targetPrice = try row.text("target_price")
        currency = try row.text("currency")
        notes = try row.optionalText("notes")
        priceProviderId = try row.optionalText("price_provider_id")
        addedPrice = try row.optionalText("added_price")
        createdAt = try row.instant("created_at")
        updatedAt = try row.instant("updated_at")
    }

    /// `mapWatchlistRow`: the row as `res.json` writes it, the NUMERIC columns as
    /// `numericColumn`'s `new Decimal(text).toNumber()` reads them.
    var json: [String: JSONValue] {
        [
            "id": .int(id),
            "name": .string(name),
            "symbol": symbol.map(JSONValue.string) ?? .null,
            "asset_class": .string(assetClass),
            "target_price": Self.number(targetPrice),
            "currency": .string(currency),
            "notes": notes.map(JSONValue.string) ?? .null,
            "price_provider_id": priceProviderId.map(JSONValue.string) ?? .null,
            "added_price": addedPrice.map(Self.number) ?? .null,
            "created_at": .string(createdAt.text),
            "updated_at": .string(updatedAt.text),
        ]
    }

    /// The entry as the research screens hold it.
    func screenValue() throws -> ResearchWatchlistItem {
        guard let price = try ScreenValue.decimal(ifPresent: Self.double(targetPrice)) else {
            throw ScreenValue.refused(targetPrice)
        }
        return ResearchWatchlistItem(
            id: WatchlistItemID(rawValue: id), name: name, symbol: symbol, assetClass: assetClass, targetPrice: price,
            addedPrice: try ScreenValue.decimal(ifPresent: addedPrice.flatMap(Self.double)),
            currency: try ScreenValue.currency(currency), notes: notes, priceProviderId: priceProviderId,
            createdAt: createdAt.text, updatedAt: updatedAt.text)
    }

    /// `numericColumn` of `@vision/shared-utils/money`.
    static func number(_ text: String) -> JSONValue {
        double(text).map { WireValue.number($0).envelopeValue } ?? .null
    }

    private static func double(_ text: String) -> Double? { (try? PrecisionDecimal.from(text))?.toNumber }
}

/// `routes/watchlist.ts` and `repositories/watchlistRepository.ts`: the CRUD over the
/// `watchlist` table of prospective investments.
///
/// The body schemas are loose: a field without a typed column (`notes`) passes through
/// untouched and the repository's allow-list decides what is written, exactly as before.
enum WatchlistArea {
    /// `WATCHLIST_ASSET_CLASSES`.
    static let assetClasses = ["stock", "etf", "crypto", "metals"]

    /// `MAX_PRICE`: NUMERIC(18,6) price columns hold at most 12 integer digits.
    static let maxPrice = 999_999_999_999.0

    /// The fields the create and update schemas emit, in their order (the order the 400
    /// message joins issues in). `nil` is an absent key, `.null` an explicit null.
    struct Input: Sendable {
        var name: WireValue?
        var symbol: WireValue?
        var priceProviderId: WireValue?  // lint:allow raw-id a provider name string, not an entity identifier
        var targetPrice: WireValue?
        var addedPrice: WireValue?
        var assetClass: String?
        var currency: String?
        var notes: WireValue?
    }

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetWatchlist.self) { request in
            let assetClass = try singleQuery(request, "asset_class")
            let page = PageParams(
                limit: .clamped(request.query("limit"), min: 1, max: 5000, fallback: 50),
                offset: .clamped(request.query("offset"), min: 0, fallback: 0))
            return try await database.run { session in
                try list(session, assetClass: assetClass, page: page)
            }
        }
        backend.serve(OpenAPIOperations.AddToWatchlist.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .object(WireObject())
            let input = try parseCreate(body)
            return try await database.run { session in
                try create(session, input)
            }
        }
        backend.serve(OpenAPIOperations.UpdateWatchlistItem.self) { request in
            let id = try pathId(request)
            let body = try RequestBody.parseWire(request.body) ?? .object(WireObject())
            let input = try parseUpdate(body)
            return try await database.run { session in
                try update(session, id: id, input: input)
            }
        }
        backend.serve(OpenAPIOperations.DeleteWatchlistItem.self) { request in
            let id = try pathId(request)
            return try await database.run { session in
                try delete(session, id: id)
            }
        }
    }

    // MARK: - Input parsing

    /// `looseText` of `lib/looseText.ts`.
    static func looseText(_ value: WireValue) -> String {
        switch value {
        case .string(let text): return text
        case .array, .object: return value.jsonText
        default: return value.wireString
        }
    }

    /// `assertMaxLength` of `lib/validation.ts`: the JavaScript `String(value)` length in
    /// UTF-16 code units.
    static func assertMaxLength(_ value: WireValue, _ maxLength: Int, _ field: String) -> String? {
        if value == .null { return nil }
        if value.wireString.utf16.count > maxLength {
            return "\(field) must be at most \(maxLength) characters"
        }
        return nil
    }

    /// `priceField`: null passes, anything else must read as a finite number within
    /// `[0, MAX_PRICE]`; `rejectZero` adds the at-or-below alert check.
    static func priceField(_ value: WireValue, _ field: String, rejectZero: Bool) -> (WireValue?, String?) {
        if value == .null { return (.null, nil) }
        let number = value.wireNumber
        guard number.isFinite else { return (nil, "\(field) must be a finite number") }
        guard number >= 0, number <= maxPrice else {
            return (nil, "\(field) must be between 0 and \(formatInteger(maxPrice))")
        }
        if rejectZero, number == 0 { return (nil, "\(field) must be greater than 0") }
        return (WireValue.number(number), nil)
    }

    /// `validateNumber`'s bounds text: `999999999999`, as JavaScript prints the integer.
    static func formatInteger(_ number: Double) -> String {
        SQLArguments.wireText(number)
    }

    /// `currencyField`: `assertCurrency` then the route's own message when it read no code.
    static func currencyField(_ value: WireValue) -> (String?, String?) {
        if value == .null { return (nil, "currency must be a 3-letter ISO code") }
        if case .string("") = value { return (nil, "currency must be a 3-letter ISO code") }
        let code = TextWhitespace.trim(value.wireString.uppercased())
        guard AccountsArea.isCurrencyCode(code) else { return (nil, "currency must be a 3-letter ISO code") }
        return (code, nil)
    }

    /// The field rules of `watchlistCreateSchema`, in schema order. `rejectZero` is the
    /// create schema's `target_price` rule; the update schema shares every other rule.
    static func fieldIssues(_ body: WireObject, rejectZero: Bool) -> (Input, [String]) {
        var input = Input()
        var issues: [String] = []
        func present(_ key: String) -> WireValue? { body[key] }
        if let value = present("name") {
            if value == .null || TextWhitespace.trim(looseText(value)).isEmpty {
                issues.append("name: name cannot be empty")
            } else if let message = assertMaxLength(value, 200, "name") {
                issues.append("name: \(message)")
            } else { input.name = value }
        }
        if let value = present("symbol") {
            if let message = assertMaxLength(value, 20, "symbol") {
                issues.append("symbol: \(message)")
            } else { input.symbol = value }
        }
        if let value = present("price_provider_id") {
            if let message = assertMaxLength(value, 200, "price_provider_id") {
                issues.append("price_provider_id: \(message)")
            } else { input.priceProviderId = value }
        }
        if let value = present("target_price") {
            let (price, issue) = priceField(value, "target_price", rejectZero: rejectZero)
            if let issue { issues.append("target_price: \(issue)") } else { input.targetPrice = price }
        }
        if let value = present("added_price") {
            let (price, issue) = priceField(value, "added_price", rejectZero: false)
            if let issue { issues.append("added_price: \(issue)") } else { input.addedPrice = price }
        }
        if let value = present("asset_class") {
            if case .string(let text) = value, assetClasses.contains(text) {
                input.assetClass = text
            } else {
                issues.append("asset_class: asset_class must be one of: \(assetClasses.joined(separator: ", "))")
            }
        }
        if let value = present("currency") {
            let (code, issue) = currencyField(value)
            if let issue { issues.append("currency: \(issue)") } else { input.currency = code }
        }
        if let value = present("notes") { input.notes = value }
        return (input, issues)
    }

    /// `watchlistCreateBodySchema`: the presence rule on the raw body first, then the field
    /// rules; `parseInput` joins the issues with `"; "`.
    static func parseCreate(_ body: WireValue?) throws -> Input {
        guard case .object(let object)? = body ?? .object(WireObject()) else {
            throw BackendHTTPError.validation("name, asset_class, and target_price are required")
        }
        let present =
            (object["name"]?.isTruthy ?? false)
            && (object["asset_class"]?.isTruthy ?? false)
            && object["target_price"] != nil && object["target_price"] != .null
        guard present else {
            throw BackendHTTPError.validation("name, asset_class, and target_price are required")
        }
        let (input, issues) = fieldIssues(object, rejectZero: true)
        guard issues.isEmpty else {
            throw BackendHTTPError.validation(issues.joined(separator: "; "))
        }
        return input
    }

    /// `watchlistUpdateSchema`: the field rules plus the `added_price` rejection, without a
    /// presence rule (PATCH allows partials).
    static func parseUpdate(_ body: WireValue?) throws -> Input {
        guard case .object(let object)? = body ?? .object(WireObject()) else { return Input() }
        var (input, issues) = fieldIssues(object, rejectZero: true)
        if let value = object["added_price"], value != .null {
            issues.append("added_price: added_price cannot be updated after creation")
            input.addedPrice = nil
        }
        guard issues.isEmpty else {
            throw BackendHTTPError.validation(issues.joined(separator: "; "))
        }
        return input
    }

    /// `idParamsSchema` through `parseItemId`: `id must be a positive integer`.
    static func pathId(_ request: InProcessRequest) throws -> Int {
        guard let raw = request.pathParameters["id"], let id = TransactionsArea.validId(.string(raw)) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        return id
    }

    /// `singleQueryValue("asset_class")` inside `bareMessages`: a repeated key is the
    /// schema's own message, bare (no `asset_class:` path prefix).
    static func singleQuery(_ request: InProcessRequest, _ name: String) throws -> String? {
        let values = request.queryItems.filter { $0.name == name }.map { $0.value ?? "" }
        guard values.count <= 1 else {
            throw BackendHTTPError.validation("\(name) must be a single value")
        }
        return values.first
    }

    // MARK: - GET /api/watchlist

    /// `getAllWithCount`: the asset-class filter, newest first, with the window's full count.
    static func list(
        _ session: BackendSession, assetClass: String?, page: PageParams
    ) throws -> Answer<ResearchWatchlistPage> {
        var clause = ""
        var arguments: [SQLValue] = []
        if let assetClass, !assetClass.isEmpty {
            clause = " WHERE w.asset_class = ?"
            arguments.append(.text(assetClass))
        }
        arguments.append(page.limit.sqlValue)
        arguments.append(page.offset.sqlValue)
        let rows = try session.rows(
            """
            SELECT w.id, w.name, w.symbol, w.asset_class, w.target_price, w.currency, w.notes,
              w.price_provider_id, w.added_price, w.created_at, w.updated_at,
              CAST(COUNT(*) OVER () AS TEXT) AS total_count
            FROM watchlist AS w\(clause)
            ORDER BY w.created_at DESC
            LIMIT ? OFFSET ?
            """,
            arguments)
        let items = try rows.map(WatchlistRow.init)
        let total = (try? rows.first?.text("total_count")).flatMap { Int($0) } ?? 0
        return Answer(
            value: ResearchWatchlistPage(
                items: try items.map { try $0.screenValue() }, total: total, limit: try page.limit.screenValue(),
                offset: try page.offset.screenValue()),
            data: .object([
                "items": .array(items.map { .object($0.json) }),
                "total": .int(total),
                "limit": page.limit.json,
                "offset": page.offset.json,
            ]))
    }

    // MARK: - POST /api/watchlist

    /// `create`: the repository's `|| null` coalescing on the loose fields and the NUMERIC
    /// writes through the driver's canonical decimal text.
    static func create(_ session: BackendSession, _ input: Input) throws -> Answer<ResearchWatchlistItem> {
        guard let name = input.name, let assetClass = input.assetClass,
            let targetPrice = input.targetPrice, targetPrice != .null
        else {
            throw BackendHTTPError.validation("name, asset_class, and target_price are required")
        }
        // `value || null`.
        func orNull(_ value: WireValue?) -> WireValue { value?.isTruthy == true ? (value ?? .null) : .null }
        let symbol = orNull(input.symbol)
        let notes = orNull(input.notes)
        let provider = orNull(input.priceProviderId)
        let addedPrice = input.addedPrice ?? .null
        let currency = input.currency ?? "EUR"
        let row = try session.row(
            """
            INSERT INTO watchlist (name, symbol, asset_class, target_price, currency, notes,
              price_provider_id, added_price)
            VALUES (?, ?, ?, vision_numeric(?, 18, 6), ?, ?, ?, vision_numeric(?, 18, 6))
            RETURNING id, name, symbol, asset_class, target_price, currency, notes,
              price_provider_id, added_price, created_at, updated_at
            """,
            [
                try sqlValue(name), try sqlValue(symbol), .text(assetClass),
                try decimalParam(targetPrice), .text(currency), try sqlValue(notes), try sqlValue(provider),
                try decimalParam(addedPrice),
            ]).map(WatchlistRow.init)
        guard let item = row else {
            throw SQLRowDecodingError(column: "watchlist", problem: "the insert returned no row")
        }
        return Answer(status: 201, value: try item.screenValue(), data: .object(item.json))
    }

    /// A JS value bound as `toSqlParam` binds it. Every column bound this way has TEXT
    /// affinity, so a double binds the text SQLite 3.53 stores for it, whatever the system
    /// SQLite renders.
    static func sqlValue(_ value: WireValue) throws -> SQLValue {
        SQLiteRealText.textAffinity(try SQLArguments.loose(value))
    }

    /// `decimalParam` of the repositories: a number binds as its decimal text, anything
    /// else raw — then `vision_numeric`'s scale rounding, as the write plugin does.
    static func decimalParam(_ value: WireValue) throws -> SQLValue {
        try SQLArguments.looseDecimal(value)
    }

    // MARK: - PATCH /api/watchlist/:id

    /// `update`: the allow-list, `target_price` through `vision_numeric`, `updated_at` in
    /// the statement; an empty patch re-reads the row.
    static func update(_ session: BackendSession, id: Int, input: Input) throws -> Answer<ResearchWatchlistItem> {
        // The repository's allow-list, in the route's destructuring order; the decimal
        // flag marks the NUMERIC column's vision_numeric write.
        let allowed: [(key: String, value: WireValue?, decimal: Bool)] = [
            ("name", input.name, false),
            ("symbol", input.symbol, false),
            ("asset_class", input.assetClass.map { WireValue.string($0) }, false),
            ("target_price", input.targetPrice, true),
            ("currency", input.currency.map { WireValue.string($0) }, false),
            ("notes", input.notes, false),
            ("price_provider_id", input.priceProviderId, false),
        ]
        let changes = allowed.filter { $0.value != nil }
        let row: WatchlistRow?
        if changes.isEmpty {
            row = try readById(session, id: id)
        } else {
            var sets: [String] = []
            var arguments: [SQLValue] = []
            for change in changes {
                guard let value = change.value else { continue }
                if change.decimal {
                    sets.append("\(change.key) = vision_numeric(?, 18, 6)")
                    arguments.append(try decimalParam(value))
                } else {
                    sets.append("\(change.key) = ?")
                    arguments.append(try sqlValue(value))
                }
            }
            sets.append("updated_at = now()")
            arguments.append(.integer(Int64(id)))
            row = try session.row(
                """
                UPDATE watchlist SET \(sets.joined(separator: ", "))
                WHERE id = ? RETURNING id, name, symbol, asset_class, target_price, currency, notes,
                  price_provider_id, added_price, created_at, updated_at
                """,
                arguments).map(WatchlistRow.init)
        }
        guard let item = row else { throw BackendHTTPError.notFound("Watchlist item not found") }
        return Answer(value: try item.screenValue(), data: .object(item.json))
    }

    // MARK: - DELETE /api/watchlist/:id

    /// `delete`: 204 when a row went, else the route's 404.
    static func delete(_ session: BackendSession, id: Int) throws -> HandlerResult {
        let deleted = try session.row(
            "DELETE FROM watchlist WHERE id = ? RETURNING id", [.integer(Int64(id))])
        guard deleted != nil else { throw BackendHTTPError.notFound("Watchlist item not found") }
        return HandlerResult(status: 204, data: .null)
    }

    // MARK: - Shared SQL

    /// `getById`.
    static func readById(_ session: BackendSession, id: Int) throws -> WatchlistRow? {
        try session.row(
            """
            SELECT id, name, symbol, asset_class, target_price, currency, notes,
              price_provider_id, added_price, created_at, updated_at
            FROM watchlist WHERE id = ?
            """,
            [.integer(Int64(id))]).map(WatchlistRow.init)
    }
}
