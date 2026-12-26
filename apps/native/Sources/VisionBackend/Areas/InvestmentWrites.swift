import Foundation
import VisionNativeCore

/// The investment writes of `services/investmentService.ts` and
/// `repositories/investmentRepository.ts`: `createInvestment`, `updateInvestment` and
/// `deleteInvestment`.
///
/// Values bind as node:sqlite bound them. The create INSERT runs through Kysely's write plugin,
/// which canonicalises the four NUMERIC columns and reads `maturity_date` as a PostgreSQL date;
/// the update is hand-written SQL, so only the decimals (`vision_numeric`) and
/// `price_updated_at` (`vision_ts`) are converted and every other column binds raw, its CHECK
/// constraint answering a 500 for a value it refuses. The writes are not wrapped in a
/// transaction, as the TypeScript repository's are not: a ticker preference written before a
/// failing UPDATE stays written.
enum InvestmentWrites {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.CreateInvestment.self) { request in
            let body = try parseBody(try RequestBody.parseWire(request.body))
            guard case .object(let fields)? = body else {
                // `const { name, asset_class } = body` over an undefined body.
                throw UnhandledJSError("Cannot destructure property 'name' of 'body' as it is undefined.")
            }
            guard isTruthy(fields["name"]), isTruthy(fields["asset_class"]) else {
                throw BackendHTTPError.validation("name and asset_class are required")
            }
            try validateProviderUrls(fields)
            return try await database.run { session in try create(session, fields) }
        }
        backend.serve(OpenAPIOperations.UpdateInvestment.self) { request in
            let id = try InvestmentsArea.pathId(request)
            let body = try parseBody(try RequestBody.parseWire(request.body))
            guard case .object(let fields)? = body else {
                // `validateProviderUrls(undefined)` reads a property of undefined.
                throw UnhandledJSError("Cannot read properties of undefined (reading 'price_provider_url')")
            }
            try validateProviderUrls(fields)
            return try await database.run { session in try update(session, id, fields) }
        }
        backend.serve(OpenAPIOperations.DeleteInvestment.self) { request in
            let id = try InvestmentsArea.pathId(request)
            return try await database.run { session in
                try remove(session, id)
                return .noContent
            }
        }
    }

    /// Deletes an investment and its trades. The schema keeps one with asset transfers or asset
    /// adjustments of an import: 409, with what to do instead. Swift only.
    static func remove(_ session: BackendSession, _ id: InvestmentID) throws {
        do {
            let removed = try session.write("DELETE FROM investments WHERE id = ?", [idValue(id)])
            guard removed > 0 else { throw BackendHTTPError.notFound("Investment not found") }
        } catch let error as DatabaseError
            where error.code == "23503" || error.code == "23001"  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
        {
            throw BackendHTTPError.conflict(
                "This holding has imported transfers or fees between accounts, so it cannot be deleted. "
                    + "Roll back that import first, or archive the holding instead.")
        }
    }

    // MARK: - The body schema

    /// `boundedNumberField`s of `investmentBodySchema`, in shape order.
    static let boundedNumbers: [(field: String, min: Double, max: Double)] = [
        ("current_price", 0, 1e12), ("interest_rate", -100, 100), ("cadastral_income", 0, 1e12),
        ("municipality_tax_rate", 0, 100),
    ]

    /// The `maxLenField`s before `currency`, in shape order.
    static let leadingLengths: [(field: String, max: Int)] = [
        ("name", 200), ("symbol", 20), ("location", 300), ("municipality", 200),
    ]

    /// The provider `maxLenField`s after `currency`, in shape order.
    static let providerLengths: [(field: String, max: Int)] = [
        ("price_provider_id", 200), ("price_provider_url", 500), ("price_provider_latest_url", 500),
        ("price_provider_latest_path", 300), ("price_provider_history_url", 500),
        ("price_provider_history_path", 300), ("price_provider_history_ts_path", 300),
        ("price_provider_history_price_path", 300),
    ]

    /// `parseInvestmentBody`: a missing body is returned unchanged; an array fails the object
    /// check; an object runs the loose schema (each field's issue in shape order, joined with
    /// "; " as `path: message`) and comes back with the transformed values.
    static func parseBody(_ body: WireValue?) throws -> WireValue? {
        guard let body else { return nil }
        guard case .object(var fields) = body else {
            throw BackendHTTPError.validation("Invalid input: expected object, received \(body.validationTypeName)")
        }
        var issues: [String] = []
        for (field, min, max) in boundedNumbers {
            guard let value = fields[field] else { continue }
            if value == .null || value == .string("") {
                fields[field] = .null
                continue
            }
            // `validateNumber`.
            let number = value.wireNumber
            if !number.isFinite {
                issues.append("\(field): \(field) must be a finite number")
            } else if number < min || number > max {
                issues.append(
                    "\(field): \(field) must be between \(SQLArguments.wireText(min)) and "
                        + "\(SQLArguments.wireText(max))")
            } else {
                fields[field] = .number(number)
            }
        }
        for (field, max) in leadingLengths { checkLength(fields[field], field, max, &issues) }
        if let value = fields["currency"] {
            // `currencyField`: `assertCurrency`, then the route's own message when it read no code.
            let code = TextWhitespace.trim(value.wireString.uppercased())
            if value == .null || value == .string("") || !AccountsArea.isCurrencyCode(code) {
                issues.append("currency: currency must be a 3-letter ISO code")
            } else {
                fields["currency"] = .string(code)
            }
        }
        for (field, max) in providerLengths { checkLength(fields[field], field, max, &issues) }
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return .object(fields)
    }

    /// `assertMaxLength`: `String(value)`'s UTF-16 length; null passes.
    static func checkLength(_ value: WireValue?, _ field: String, _ max: Int, _ issues: inout [String]) {
        guard let value, value != .null else { return }
        if value.wireString.utf16.count > max {
            issues.append("\(field): \(field) must be at most \(max) characters")
        }
    }

    /// `PROVIDER_URL_FIELDS`.
    static let providerURLFields = ["price_provider_url", "price_provider_latest_url", "price_provider_history_url"]

    /// `validateProviderUrls`: `assertPublicHttpUrl(String(value), { resolveDns: false })` for
    /// each set provider URL.
    static func validateProviderUrls(_ fields: WireObject) throws {
        for field in providerURLFields {
            guard let value = fields[field], value != .null, value != .string("") else { continue }
            do {
                try URLSafety.assertPublicHTTPWithoutDNS(value.wireString)
            } catch let blocked as URLSafety.Blocked {
                throw BackendHTTPError.validation("Invalid \(field): \(blocked.message)")
            }
        }
    }

    // MARK: - Create

    /// `VALID_ASSET_CLASSES`.
    static let assetClasses: Set<String> = ["stock", "etf", "crypto", "metals", "real_estate", "savings", "bond"]

    /// `investmentRepository.create`: the trimmed name, the supported class, the normalised and
    /// unique symbol, then the INSERT with each column's default.
    static func create(_ session: BackendSession, _ fields: WireObject) throws -> HandlerResult {
        var name = fields["name"] ?? .null
        if case .string(let text) = name { name = .string(TextWhitespace.trim(text)) }
        guard isTruthy(name) else { throw BackendHTTPError.validation("name is required") }
        let assetClassValue = fields["asset_class"] ?? .null
        guard case .string(let assetClass) = assetClassValue, assetClasses.contains(assetClass) else {
            throw BackendHTTPError.validation("Unsupported asset_class: \(assetClassValue.wireString)")
        }
        let symbol = normalizeSymbol(fields["symbol"])
        if case .string(let text)? = symbol, !text.isEmpty {
            try ensureSymbolIsUnique(session, symbol, excluding: nil)
        }

        /// `value || null`.
        func orNull(_ value: WireValue?) throws -> SQLValue {
            guard isTruthy(value) else { return .null }
            return try textSQL(value)
        }
        /// `blankOrZeroToNull`, then the plugin's canonical decimal.
        func blankOrZero(_ value: WireValue?, _ precision: Int, _ scale: Int) throws -> SQLValue {
            if value == .number(0) || value == .string("") { return .null }
            return try canonicalDecimal(value, precision, scale)
        }
        let maturity: SQLValue
        if isTruthy(fields["maturity_date"]), case .string(let text)? = fields["maturity_date"] {
            maturity = .text(try session.time.dateInputText(text))
        } else {
            maturity = try orNull(fields["maturity_date"])
        }
        // `currency = EUR` applies only to an absent key; the schema left a valid code otherwise.
        let currency = try fields["currency"].map { try textSQL($0) } ?? .text("EUR")
        // `price_provider || "manual"`, bound raw: the CHECK refuses an unknown provider.
        var provider = SQLValue.text("manual")
        if isTruthy(fields["price_provider"]) { provider = try textSQL(fields["price_provider"]) }
        let columns: [(String, SQLValue)] = [
            ("name", try textSQL(name)),
            ("symbol", try orNull(symbol)),
            ("asset_class", .text(assetClass)),
            ("currency", currency),
            ("current_price", try blankOrZero(fields["current_price"], 18, 6)),
            ("interest_rate", try blankOrZero(fields["interest_rate"], 8, 4)),
            ("maturity_date", maturity),
            ("location", try orNull(fields["location"])),
            ("municipality", try orNull(fields["municipality"])),
            ("cadastral_income", try canonicalDecimal(fields["cadastral_income"], 12, 2)),
            ("municipality_tax_rate", try canonicalDecimal(fields["municipality_tax_rate"], 8, 4)),
            ("notes", try orNull(fields["notes"])),
            ("price_provider", provider),
            ("price_provider_id", try orNull(fields["price_provider_id"])),
            ("price_provider_url", try orNull(fields["price_provider_url"])),
            ("price_provider_latest_url", try orNull(fields["price_provider_latest_url"])),
            ("price_provider_latest_path", try orNull(fields["price_provider_latest_path"])),
            ("price_provider_history_url", try orNull(fields["price_provider_history_url"])),
            ("price_provider_history_path", try orNull(fields["price_provider_history_path"])),
            ("price_provider_history_ts_path", try orNull(fields["price_provider_history_ts_path"])),
            ("price_provider_history_price_path", try orNull(fields["price_provider_history_price_path"])),
        ]
        let sql = "INSERT INTO investments (\(columns.map(\.0).joined(separator: ", "))) VALUES ("
            + Array(repeating: "?", count: columns.count).joined(separator: ", ") + ") RETURNING *"
        guard let row = try session.rows(sql, columns.map(\.1)).first else {
            throw UnhandledJSError("INSERT ... RETURNING returned no row")
        }
        return HandlerResult(status: 201, data: .object(try InvestmentsArea.investmentJson(row, includeTicker: false)))
    }

    // MARK: - Update

    /// The `allowed` column list of `investmentRepository.update`.
    static let updatableColumns: Set<String> = [
        "name", "symbol", "currency", "current_price", "interest_rate", "maturity_date", "location",
        "municipality", "cadastral_income", "municipality_tax_rate", "notes", "is_active", "price_provider",
        "price_provider_id", "price_provider_url", "price_provider_latest_url", "price_provider_latest_path",
        "price_provider_history_url", "price_provider_history_path", "price_provider_history_ts_path",
        "price_provider_history_price_path", "price_updated_at",
    ]

    /// The one updatable column without TEXT affinity besides the decimals and `price_updated_at`.
    static let integerColumns: Set<String> = ["is_active"]

    /// `INVESTMENT_DECIMAL_COLUMNS`.
    static let decimalColumns: [String: (Int, Int)] = [
        "current_price": (18, 6), "interest_rate": (8, 4), "cadastral_income": (12, 2),
        "municipality_tax_rate": (8, 4),
    ]

    /// `investmentRepository.update`: the existing row (else 404), the fixed asset class, the
    /// normalised unique symbol, the ticker preference upsert, then the allowed SET clauses.
    static func update(_ session: BackendSession, _ id: InvestmentID, _ body: WireObject) throws -> HandlerResult {
        // One transaction: a refused update no longer leaves its ticker preference written
        // (Astra report 9 #10).
        try session.transaction { try unguardedUpdate(session, id, body) }
    }

    private static func unguardedUpdate(
        _ session: BackendSession, _ id: InvestmentID, _ body: WireObject
    ) throws -> HandlerResult {
        guard let existing = try readById(session, id) else {
            throw BackendHTTPError.notFound("Investment not found")
        }
        let stored = try PricesArea.investment(session, id)
        if let assetClass = body["asset_class"], assetClass != existing["asset_class"].flatMap(asWireValue) {
            throw BackendHTTPError.validation("asset_class cannot be changed")
        }
        let showInTicker = body["show_in_ticker"]
        var fields = body
        fields["show_in_ticker"] = nil
        if fields.has("symbol") {
            let symbol = normalizeSymbol(fields["symbol"])
            guard isTruthy(symbol) else { throw BackendHTTPError.validation("symbol is required") }
            try ensureSymbolIsUnique(session, symbol, excluding: id)
            fields["symbol"] = symbol
        }
        if let showInTicker {
            // `setTickerPreference` through the write plugin: `booleanInput`, and the DO UPDATE
            // stamps `updated_at`.
            _ = try session.write(
                """
                INSERT INTO investment_ticker_prefs (investment_id, show_in_ticker) VALUES (?, ?) \
                ON CONFLICT (investment_id) DO UPDATE SET show_in_ticker = excluded.show_in_ticker, \
                updated_at = now()
                """, [idValue(id), try PlannedArea.booleanSQL(showInTicker)])
        }

        var clauses: [String] = []
        var arguments: [SQLValue] = []
        for (column, value) in fields.entries where updatableColumns.contains(column) {
            if let typmod = decimalColumns[column] {
                clauses.append("\(column) = vision_numeric(?, \(typmod.0), \(typmod.1))")
                arguments.append(try PlannedArea.decimalSQL(value))
            } else if column == "price_updated_at" {  // lint:allow string-literal-compare the column `investmentSetClause` reads with vision_ts
                clauses.append("\(column) = vision_ts(?)")
                arguments.append(try PlannedArea.looseSQL(value))
            } else {
                clauses.append("\(column) = ?")
                arguments.append(try integerColumns.contains(column) ? PlannedArea.looseSQL(value) : textSQL(value))
            }
        }
        if clauses.isEmpty {
            if showInTicker == nil { return HandlerResult(data: .object(existing)) }
            return try reread(session, id)
        }
        let rows = try session.rows(
            "UPDATE investments SET \(clauses.joined(separator: ", ")), updated_at = now() WHERE id = ? RETURNING *",
            arguments + [idValue(id)])
        guard let row = rows.first else { throw BackendHTTPError.notFound("Investment not found") }
        let pricesChanged = try stored.map { before -> Bool in
            if let source = try PricesArea.closeSource(PricesArea.Investment(row)),
                source != PricesArea.closeSource(before)
            {
                // The stored closes are another instrument's. A holding that is priced by hand from
                // now on keeps them: no source would bring them back.
                _ = try session.write("DELETE FROM asset_price_history WHERE investment_id = ?", [idValue(id)])
                return false
            }
            return try convertPrices(
                session, before, to: AccountsArea.storedCurrencyCode(row.optionalText("currency")),
                keepsPrice: fields.has("current_price"))
        }
        if showInTicker != nil || pricesChanged == true { return try reread(session, id) }
        return HandlerResult(data: .object(try InvestmentsArea.investmentJson(row, includeTicker: false)))
    }

    /// The prices of a provider that names its currency are stored converted to the holding's. A
    /// change of that currency converts the stored prices too, each close at its own day's rate; one
    /// without a rate goes, and the next refresh fetches it. A price typed by hand or read from the
    /// user's own address is only a number and stays. Answers whether it converted.
    private static func convertPrices(
        _ session: BackendSession, _ stored: PricesArea.Investment,
        to currency: String, keepsPrice: Bool  // lint:allow raw-currency the normalized stored code
    ) throws -> Bool {
        let old = AccountsArea.storedCurrencyCode(stored.currency)
        guard old != currency, PricesArea.cacheKey(stored) != nil,
            stored.provider != "custom",  // lint:allow string-literal-compare the recorded provider name, from the investment column
            try !QuoteBasis.isStale(session, stored)  // stored as they came: the next backfill replaces them
        else { return false }
        let id = SQLValue.integer(Int64(stored.id))
        let latest = try AccountsArea.latestRatesToEur(session)
        let index = try PricesArea.historicalRateIndex(session, currencies: [old, currency])
        func converted(_ price: PrecisionDecimal, on day: String?) -> SQLValue? {
            func rate(_ code: String) -> PrecisionDecimal? {
                guard let day else { return latest[code] }
                return PricesArea.findRate(index, code, day).flatMap { try? PrecisionDecimal($0) }
            }
            guard let from = rate(old), let to = rate(currency), to.gt(.zero),
                let value = try? price.times(from).dividedBy(to)
            else { return nil }
            return .text(value.toFixed)
        }
        for row in try session.rows(
            "SELECT id, CAST(price_date AS TEXT) AS day, close_price FROM asset_price_history WHERE investment_id = ?", [id])
        {
            let close = SQLValue.integer(try row.int64("id"))
            let price = try PrecisionDecimal.from(try row.text("close_price"))
            if let value = converted(price, on: try row.text("day")) {
                _ = try session.write(
                    "UPDATE asset_price_history SET close_price = vision_numeric(?, 18, 6), updated_at = now()"
                        + " WHERE id = ?", [value, close])
            } else {
                _ = try session.write("DELETE FROM asset_price_history WHERE id = ?", [close])
            }
        }
        guard !keepsPrice, let price = try session.row(
            "SELECT current_price FROM investments WHERE id = ? AND current_price IS NOT NULL", [id])
        else { return true }
        _ = try session.write(
            "UPDATE investments SET current_price = vision_numeric(?, 18, 6) WHERE id = ?",
            [converted(try PrecisionDecimal.from(try price.text("current_price")), on: nil) ?? .null, id])
        return true
    }

    /// `getById` after the write: the joined row, or the service's 404 when it vanished.
    static func reread(_ session: BackendSession, _ id: InvestmentID) throws -> HandlerResult {
        guard let row = try readById(session, id) else { throw BackendHTTPError.notFound("Investment not found") }
        return HandlerResult(data: .object(row))
    }

    /// `investmentRepository.getById`: the row with its ticker preference.
    static func readById(_ session: BackendSession, _ id: InvestmentID) throws -> [String: JSONValue]? {
        guard let row = try session.row(PricesArea.investmentSelect + " WHERE i.id = ?", [idValue(id)]) else {
            return nil
        }
        return try InvestmentsArea.investmentJson(row)
    }

    // MARK: - Shared rules

    /// `normalizeSymbol`: a string is trimmed and upper-cased; anything else is unchanged.
    static func normalizeSymbol(_ value: WireValue?) -> WireValue? {
        guard case .string(let text)? = value else { return value }
        return .string(TextWhitespace.trim(text).uppercased())
    }

    /// `ensureSymbolIsUnique`: SQLite's `LOWER` on both sides, the symbol bound as given.
    static func ensureSymbolIsUnique(
        _ session: BackendSession, _ symbol: WireValue?, excluding id: InvestmentID?
    ) throws {
        var sql = "SELECT id FROM investments WHERE LOWER(symbol) = LOWER(?)"
        var arguments = [try textSQL(symbol)]
        if let id {
            sql += " AND id <> ?"
            arguments.append(idValue(id))
        }
        if try session.row(sql + " LIMIT 1", arguments) != nil {
            throw BackendHTTPError.validation("symbol must be unique")
        }
    }

    /// A raw value bound to a TEXT column: `looseSQL`, except a double binds the text SQLite 3.53
    /// stores for it, so the stored text does not depend on the system SQLite version.
    static func textSQL(_ value: WireValue?) throws -> SQLValue {
        SQLiteRealText.textAffinity(try PlannedArea.looseSQL(value))
    }

    /// The write plugin's `canonicalDecimal` for a NUMERIC(p, s) column: a number prints as
    /// `String(n)`, a string is read as written, both are rounded half away from zero to the
    /// scale (a 22003 past the precision); null stays NULL.
    static func canonicalDecimal(_ value: WireValue?, _ precision: Int, _ scale: Int) throws -> SQLValue {
        switch value {
        case nil, .null?:
            return .null
        case .string(let text)?:
            return .text(try ExactDecimal.parse(text).coerced(precision: precision, scale: scale).description)
        case .number(let number)?:
            return .text(
                try ExactDecimal.parse(SQLArguments.wireText(number))
                    .coerced(precision: precision, scale: scale).description)
        default:
            return try PlannedArea.looseSQL(value)
        }
    }

    /// JavaScript truthiness of a body value; an absent key is `undefined`.
    static func isTruthy(_ value: WireValue?) -> Bool {
        switch value {
        case nil, .null?: return false
        case .bool(let flag)?: return flag
        case .number(let number)?: return number != 0 && !number.isNaN
        case .string(let text)?: return !text.isEmpty
        case .array?, .object?: return true
        }
    }

    /// The stored `asset_class` as the body value it is compared with (`!==`).
    static func asWireValue(_ json: JSONValue) -> WireValue? {
        if case .string(let text) = json { return .string(text) }
        return nil
    }

    static func idValue(_ id: InvestmentID) -> SQLValue {
        .integer(Int64(id.rawValue))
    }
}
