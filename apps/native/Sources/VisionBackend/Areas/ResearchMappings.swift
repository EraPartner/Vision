import Foundation
import VisionNativeCore

/// `routes/research.ts`'s mapping routes and `services/research/researchMappingService.ts` +
/// `repositories/instrumentProviderMapRepository.ts` (ADR-079): the cross-provider symbol map
/// — the user-confirmed anchor against silent wrong-instrument merges. `resolve` auto-proposes
/// per provider over the search-capable adapters, `audit` cross-checks the mapped providers'
/// quotes for currency and price agreement, and the rest is the plain table CRUD.
enum ResearchMappingsArea {
    static func register(_ backend: inout InProcessBackend, stack: ResearchStack) {
        let service = ResearchMappingService(database: stack.database, stack: stack)
        backend.serve(OpenAPIOperations.ResearchListMappings.self) { request in
            let instrumentKey = try ResearchReadsArea.required(
                request, "instrument_key", "instrument_key required")
            let keyType = try Self.keyType(try ResearchReadsArea.single(request, "key_type"))
            let rows = try await service.list(instrumentKey, keyType)
            return HandlerResult(data: .object([
                "items": .array(rows.map { .object($0.json) }),
                "total": .double(Double(rows.count)),
            ]))
        }
        backend.serve(OpenAPIOperations.ResearchResolveMappings.self) { request in
            let fields = Self.bodyFields(try RequestBody.parseWire(request.body))
            let instrumentKey = try Self.requiredInstrumentKey(fields?["instrument_key"])
            let keyType = try Self.keyType(try Self.single(fields?["key_type"]))
            let query = try Self.requiredQuery(fields?["query"])
            let investmentId = try Self.optionalInvestmentId(fields?["investment_id"])
            let assetClass = Self.orNil(try Self.single(fields?["asset_class"]))
            let result = try await service.resolve(
                instrumentKey: instrumentKey, keyType: keyType, assetClass: assetClass,
                query: query, investmentId: investmentId)
            return HandlerResult(data: .object([
                "instrument_key": .string(result.instrumentKey),
                "key_type": .string(result.keyType),
                "proposals": .array(result.proposals.map { .object($0) }),
                "existing": .array(result.existing.map { .object($0.json) }),
            ]))
        }
        backend.serve(OpenAPIOperations.ResearchSaveMappings.self) { request in
            let fields = Self.bodyFields(try RequestBody.parseWire(request.body))
            let instrumentKey = try Self.requiredInstrumentKey(fields?["instrument_key"])
            let keyType = try Self.keyType(try Self.single(fields?["key_type"]))
            let mappings = try Self.mappings(fields?["mappings"])
            let rows = try await service.save(
                instrumentKey: instrumentKey, keyType: keyType, mappings: mappings)
            return HandlerResult(data: .object([
                "items": .array(rows.map { .object($0.json) }),
                "total": .double(Double(rows.count)),
            ]))
        }
        backend.serve(OpenAPIOperations.ResearchDeleteMapping.self) { request in
            let id = try Self.pathId(request)
            _ = try await service.remove(id)
            return HandlerResult.noContent
        }
        backend.serve(OpenAPIOperations.ResearchAuditMappings.self) { request in
            let fields = Self.bodyFields(try RequestBody.parseWire(request.body))
            let instrumentKey = try Self.requiredInstrumentKey(fields?["instrument_key"])
            let keyType = try Self.keyType(try Self.single(fields?["key_type"]))
            let result = try await service.audit(instrumentKey: instrumentKey, keyType: keyType)
            return HandlerResult(data: .object([
                "ok": .bool(result.ok),
                "quotes": .array(result.quotes.map { .object($0) }),
                "discrepancies": .array(result.discrepancies.map { .object($0) }),
            ]))
        }
    }

    // MARK: - Input schemas

    /// `looseText` over a body value: arrays join their leaves with commas, objects are JSON.
    static func looseText(_ value: WireValue?) -> String {
        guard let value else { return "undefined" }
        switch value {
        case .null: return "null"
        case .string(let text): return text
        case .array(let items): return items.map { looseText($0) }.joined(separator: ",")
        case .object: return value.jsonText
        case .bool, .number: return value.wireString
        }
    }

    /// `single` over a body value.
    static func single(_ value: WireValue?) throws -> String {
        if case .array(let items)? = value {
            return items.isEmpty ? "" : TextWhitespace.trim(looseText(items.first))
        }
        // `if (value == null) return ""`.
        guard let value, value != .null else { return "" }
        return TextWhitespace.trim(looseText(value))
    }

    /// `bodyFields`: a missing or non-object body has no fields.
    static func bodyFields(_ body: WireValue?) -> WireObject? {
        if case .object(let fields)? = body { return fields }
        return nil
    }

    /// `orNil` over the trimmed body value.
    static func orNil(_ value: String) -> String? {
        value.isEmpty ? nil : value
    }

    /// `instrumentKeySchema`: the required `instrument_key`.
    static func requiredInstrumentKey(_ value: WireValue?) throws -> String {
        let key = try single(value)
        guard !key.isEmpty else { throw BackendHTTPError.validation("instrument_key required") }
        return key
    }

    /// `keyTypeSchema`'s two accepted spellings.
    static let isinKeyType = "isin"
    static let internalKeyType = "internal"

    /// `keyTypeSchema`: the trimmed value or `isin`, within the enum.
    static func keyType(_ value: String) throws -> String {
        let keyType = value.isEmpty ? Self.isinKeyType : value
        guard [Self.isinKeyType, Self.internalKeyType].contains(keyType) else {
            throw BackendHTTPError.validation("key_type must be 'isin' or 'internal'")
        }
        return keyType
    }

    /// `querySchema`: the resolve route's required `query`.
    static func requiredQuery(_ value: WireValue?) throws -> String {
        let query = try single(value)
        guard !query.isEmpty else { throw BackendHTTPError.validation("query required") }
        return query
    }

    /// `assertOptionalId` over `investment_id`: absent and empty answer no holding, anything
    /// else must be a positive integer (the exact id, never parseInt's leading digits).
    static func optionalInvestmentId(_ value: WireValue?) throws -> Int? {
        switch value {
        case nil, .null?:
            return nil
        case .string(let text)?:
            if text.isEmpty { return nil }
            guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else {
                throw BackendHTTPError.validation("investment_id must be a positive integer")
            }
            let parsed = Double(text) ?? 0
            guard parsed >= 1, parsed <= 2_147_483_647, parsed == parsed.rounded(.down) else {
                throw BackendHTTPError.validation("investment_id must be a positive integer")
            }
            return Int(parsed)
        case .number(let value)?:
            guard value >= 1, value <= 2_147_483_647, value == value.rounded(.down) else {
                throw BackendHTTPError.validation("investment_id must be a positive integer")
            }
            return Int(value)
        case .bool?, .array?, .object?:
            throw BackendHTTPError.validation("investment_id must be a positive integer")
        }
    }

    /// `mappingItemSchema`'s optional text leaves: a string or null, anything else the issue.
    static func optionalMappingText(
        _ fields: WireObject, _ key: String, _ index: Int, _ issues: inout InputIssues
    ) -> String? {
        switch fields[key] {
        case nil, .null?:
            return nil
        case .string(let text)?:
            return text
        case let other?:
            issues.add(
                "\(index).\(key)",
                InputIssues.expected("string", received: Self.jsonValue(other)))
            return nil
        }
    }

    /// One parsed `mappingItemSchema` entry.
    struct MappingInput: Sendable {
        let provider: String
        let providerSymbol: String?
        let resolvedName: String?
        let exchange: String?
        let currency: String?
        let status: String?
    }

    /// `mappingsArraySchema`: a non-empty array of loose mapping objects.
    static func mappings(_ value: WireValue?) throws -> [MappingInput] {
        guard case .array(let items)? = value, !items.isEmpty else {
            throw BackendHTTPError.validation("mappings must be a non-empty array")
        }
        var issues = InputIssues()
        var out: [MappingInput] = []
        for (index, item) in items.enumerated() {
            guard case .object(let fields) = item else {
                issues.add(
                    "\(index)", InputIssues.expected("object", received: Self.jsonValue(item)))
                continue
            }
            var provider: String? = nil
            switch fields["provider"] {
            case .string(let text)?:
                if text.isEmpty {
                    issues.add(
                        "\(index).provider", "Too small: expected string to have >=1 characters")
                } else {
                    provider = text
                }
            case let other:
                issues.add(
                    "\(index).provider",
                    InputIssues.expected("string", received: Self.jsonValue(other)))
            }
            out.append(
                MappingInput(
                    provider: provider ?? "",
                    providerSymbol: Self.optionalMappingText(
                        fields, "providerSymbol", index, &issues)
                        ?? Self.optionalMappingText(fields, "provider_symbol", index, &issues),
                    resolvedName: Self.optionalMappingText(
                        fields, "resolvedName", index, &issues)
                        ?? Self.optionalMappingText(fields, "resolved_name", index, &issues),
                    exchange: Self.optionalMappingText(fields, "exchange", index, &issues),
                    currency: Self.optionalMappingText(fields, "currency", index, &issues),
                    status: Self.optionalMappingText(fields, "status", index, &issues)))
        }
        try issues.check()
        return out
    }

    /// A WireValue view of an `objectValue` leaf, for the issue messages.
    static func jsonValue(_ value: WireValue?) -> JSONValue? {
        value.map { item in
            switch item {
            case .null: return .null
            case .bool(let flag): return .bool(flag)
            case .number(let number): return .double(number)
            case .string(let text): return .string(text)
            case .array(let items): return .array(items.map { Self.jsonValue($0) ?? .null })
            case .object(let object):
                return .object(
                    Dictionary(
                        object.entries.map { ($0.0, Self.jsonValue($0.1) ?? .null) },
                        uniquingKeysWith: { _, last in last }))
            }
        }
    }

    /// `validateIdParam` over the `:id` path segment.
    static func pathId(_ request: InProcessRequest) throws -> Int {
        guard let raw = request.pathParameters["id"] else { return 0 }
        guard !raw.isEmpty, raw.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        let parsed = Double(raw) ?? 0
        guard parsed >= 1, parsed <= 2_147_483_647, parsed == parsed.rounded(.down) else {
            throw BackendHTTPError.validation("id must be a positive integer")
        }
        return Int(parsed)
    }
}

/// One `instrument_provider_map` row as `checkedRows` reads it and `res.json` writes it.
struct InstrumentProviderMapRow: Sendable {
    var id = 0
    var instrumentKey = ""
    var keyType = ""
    var provider = ""
    var providerSymbol: String? = nil
    var resolvedName: String? = nil
    var exchange: String? = nil
    var currency: String? = nil
    var status = ""
    var verifiedAt: String? = nil
    var createdAt = ""
    var updatedAt = ""

    init() {}

    init(_ row: SQLRow) throws {
        id = (try? row.integerId("id")) ?? 0
        instrumentKey = (try? row.text("instrument_key")) ?? ""
        keyType = (try? row.text("key_type")) ?? ""
        provider = (try? row.text("provider")) ?? ""
        providerSymbol = try? row.optionalText("provider_symbol")
        resolvedName = try? row.optionalText("resolved_name")
        exchange = try? row.optionalText("exchange")
        currency = try? row.optionalText("currency")
        status = (try? row.text("status")) ?? ""
        verifiedAt = (try? row.optionalText("verified_at")) == nil ? nil : (try? row.instant("verified_at"))?.text
        createdAt = (try? row.instant("created_at"))?.text ?? ""
        updatedAt = (try? row.instant("updated_at"))?.text ?? ""
    }

    /// The mapping as the research screens hold it.
    var screenValue: ResearchMapping {
        ResearchMapping(
            id: InstrumentProviderMappingID(rawValue: id), instrumentKey: instrumentKey, keyType: keyType,
            provider: provider, providerSymbol: providerSymbol, resolvedName: resolvedName, exchange: exchange,
            currency: currency, verifiedAt: verifiedAt, status: status, createdAt: createdAt, updatedAt: updatedAt)
    }

    /// The row as JSON: the nullable text columns as explicit nulls, the timestamps in their
    /// canonical form.
    var json: [String: JSONValue] {
        [
            "id": .int(id),
            "instrument_key": .string(instrumentKey),
            "key_type": .string(keyType),
            "provider": .string(provider),
            "provider_symbol": providerSymbol.map(JSONValue.string) ?? .null,
            "resolved_name": resolvedName.map(JSONValue.string) ?? .null,
            "exchange": exchange.map(JSONValue.string) ?? .null,
            "currency": currency.map(JSONValue.string) ?? .null,
            "status": .string(status),
            "verified_at": verifiedAt.map(JSONValue.string) ?? .null,
            "created_at": .string(createdAt),
            "updated_at": .string(updatedAt),
        ]
    }
}

/// The mapping service: the table CRUD and the resolve/audit walks over the adapter stack.
struct ResearchMappingService: Sendable {
    let database: BackendDatabase
    let stack: ResearchStack

    /// The relative price agreement tolerance of the self-audit.
    static let auditPriceTolerance = 0.05
    /// The stored status a confirmed mapping carries.
    static let confirmedStatus = "confirmed"

    /// `listByInstrument`: every mapping of one instrument, ordered by provider.
    func list(_ instrumentKey: String, _ keyType: String) async throws -> [InstrumentProviderMapRow] {
        try await database.run { session in
            try session.rows(
                """
                SELECT id, instrument_key, key_type, provider, provider_symbol, resolved_name,
                       exchange, currency, status, verified_at, created_at, updated_at
                FROM instrument_provider_map
                WHERE instrument_key = ? AND key_type = ?
                ORDER BY provider ASC
                """,
                [.text(instrumentKey), .text(keyType)]).map(InstrumentProviderMapRow.init)
        }
    }

    /// `upsert`: the (instrument_key, key_type, provider) conflict replaces the mapping's
    /// symbol, name, exchange, currency and status, stamping `updated_at`.
    func upsert(_ mapping: ResearchMappingsArea.MappingInput, instrumentKey: String, keyType: String)
        async throws
    {
        try await database.run { session in
            try session.write(
                """
                INSERT INTO instrument_provider_map (instrument_key, key_type, provider,
                  provider_symbol, resolved_name, exchange, currency, status, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, now())
                ON CONFLICT (instrument_key, key_type, provider) DO UPDATE SET
                  provider_symbol = excluded.provider_symbol,
                  resolved_name = excluded.resolved_name,
                  exchange = excluded.exchange,
                  currency = excluded.currency,
                  status = excluded.status,
                  updated_at = now()
                """,
                [
                    .text(instrumentKey), .text(keyType), .text(mapping.provider),
                    mapping.providerSymbol.map { SQLValue.text($0) } ?? SQLValue.null,
                    mapping.resolvedName.map { SQLValue.text($0) } ?? SQLValue.null,
                    mapping.exchange.map { SQLValue.text($0) } ?? SQLValue.null,
                    mapping.currency.map { SQLValue.text($0) } ?? SQLValue.null,
                    .text(mapping.status ?? "confirmed"),
                ])
        }
    }

    /// `deleteById`: the idempotent hard delete.
    func remove(_ id: Int) async throws -> Bool {
        try await database.run { session in
            let row = try session.row(
                "DELETE FROM instrument_provider_map WHERE id = ? RETURNING id", [.integer(Int64(id))])
            return row != nil
        }
    }

    /// `markVerified`: stamp every mapping of the instrument after a self-audit.
    func markVerified(_ instrumentKey: String, _ keyType: String) async throws {
        try await database.run { session in
            _ = try session.write(
                "UPDATE instrument_provider_map SET verified_at = now() WHERE instrument_key = ? AND key_type = ?",
                [.text(instrumentKey), .text(keyType)])
        }
    }

    /// One held investment as the pre-seed reads it.
    struct Holding: Sendable {
        let name: String
        let currency: String?
        let priceProvider: String?
        let priceProviderId: String?  // lint:allow raw-id the holding's provider symbol column, as stored
    }

    /// `investments.getById`: the row or nil.
    func holding(_ investmentId: Int) async -> Holding? {  // lint:allow raw-id the investments table id the resolve pre-seeds from
        await DiagnosticLog.shared.attempt("research holding") {
            try await database.run { session in try Self.holding(session, investmentId) }
        } ?? nil
    }

    // lint:allow raw-id the investments table id the resolve pre-seeds from
    private static func holding(_ session: BackendSession, _ investmentId: Int) throws -> Holding? {
        try session.row(
            "SELECT name, currency, price_provider, price_provider_id FROM investments WHERE id = ?",
            [.integer(Int64(investmentId))]
        ).map { row in
            Holding(
                name: try row.text("name"), currency: try row.optionalText("currency"),
                priceProvider: try row.optionalText("price_provider"),
                priceProviderId: try row.optionalText("price_provider_id"))
        }
    }

    // MARK: resolve

    struct ResolveResult: Sendable {
        let instrumentKey: String
        let keyType: String
        let proposals: [[String: JSONValue]]
        let existing: [InstrumentProviderMapRow]
    }

    /// `resolve`: the per-provider proposals, without persisting. Confirmed stored mappings
    /// win, a held provider is pre-seed confirmed and skips its live search, and the rest run
    /// the search-capable keyed providers in the capability chain's order.
    func resolve(
        instrumentKey: String, keyType: String, assetClass: String?, query: String,
        investmentId: Int?  // lint:allow raw-id the investments table id the resolve pre-seeds from
    ) async throws -> ResolveResult {
        // A failed read is an error, not "no mappings": reading it as empty would propose a
        // new mapping for an instrument already confirmed (Astra audit-102 #76).
        await stack.loadKeys()
        let existing = try await list(instrumentKey, keyType)
        var existingByProvider: [String: InstrumentProviderMapRow] = [:]
        for row in existing { existingByProvider[row.provider] = row }

        var holdingByProvider: [String: [String: JSONValue]] = [:]
        if let investmentId, let held = await holding(investmentId),
            let provider = held.priceProvider, let symbol = held.priceProviderId,
            !provider.isEmpty, !symbol.isEmpty
        {
            var proposal: [String: JSONValue] = [
                "provider": .string(provider),
                "status": .string("confirmed"),
                "providerSymbol": .string(symbol),
                "resolvedName": .string(held.name),
            ]
            if let currency = held.currency { proposal["currency"] = .string(currency) }
            proposal["fromHolding"] = .bool(true)
            holdingByProvider[provider] = proposal
        }

        var providerOrder = ResearchStack.providerChain(.search, assetClass)
        for row in existing where !providerOrder.contains(row.provider) {
            providerOrder.append(row.provider)
        }
        for provider in holdingByProvider.keys where !providerOrder.contains(provider) {
            providerOrder.append(provider)
        }

        var proposals: [[String: JSONValue]] = []
        for provider in providerOrder {
            let stored = existingByProvider[provider]
            if let stored, stored.status == ResearchMappingService.confirmedStatus {
                proposals.append(Self.fromStore(provider, stored, Self.confirmedStatus))
                continue
            }
            if let held = holdingByProvider[provider] {
                proposals.append(held)
                continue
            }
            guard stack.supports(provider, .search), stack.isKeyed(provider) else {
                if let stored {
                    proposals.append(Self.fromStore(provider, stored, stored.status))
                } else {
                    proposals.append(["provider": .string(provider), "status": .string("unavailable")])
                }
                continue
            }
            switch await stack.ask(provider, { try await $0.search?(query) }) {
            case .overQuota:
                proposals.append([
                    "provider": .string(provider), "status": .string("skipped"),
                    "reason": .string("quota"),
                ])
            case .answer(let result):
                let items = result["items"]?.arrayValue ?? []
                guard let top = items.first?.objectValue else {
                    proposals.append(["provider": .string(provider), "status": .string("none")])
                    continue
                }
                var proposal: [String: JSONValue] = [
                    "provider": .string(provider),
                    "status": .string("auto"),
                ]
                if let symbol = top["symbol"] { proposal["providerSymbol"] = symbol.envelopeValue }
                if let name = top["name"] { proposal["resolvedName"] = name.envelopeValue }
                if let exchange = top["exchange"] { proposal["exchange"] = exchange.envelopeValue }
                proposal["candidates"] = .array(Array(items.prefix(5)).map { $0.envelopeValue })
                proposals.append(proposal)
            case .failed(let error):
                proposals.append([
                    "provider": .string(provider), "status": .string("error"),
                    "error": .string(failureText(error)),
                ])
            }
        }
        return ResolveResult(
            instrumentKey: instrumentKey, keyType: keyType, proposals: proposals, existing: existing)
    }

    /// `fromStore`.
    static func fromStore(
        _ provider: String, _ row: InstrumentProviderMapRow, _ status: String
    ) -> [String: JSONValue] {
        [
            "provider": .string(provider),
            "status": .string(status),
            "providerSymbol": row.providerSymbol.map(JSONValue.string) ?? .null,
            "resolvedName": row.resolvedName.map(JSONValue.string) ?? .null,
            "exchange": row.exchange.map(JSONValue.string) ?? .null,
            "currency": row.currency.map(JSONValue.string) ?? .null,
            "fromStore": .bool(true),
        ]
    }

    // MARK: save

    /// `save`: the upserts, then the refreshed list.
    func save(
        instrumentKey: String, keyType: String, mappings: [ResearchMappingsArea.MappingInput]
    ) async throws -> [InstrumentProviderMapRow] {
        for mapping in mappings {
            try await upsert(mapping, instrumentKey: instrumentKey, keyType: keyType)
        }
        return try await list(instrumentKey, keyType)
    }

    // MARK: audit

    struct AuditResult: Sendable {
        let ok: Bool
        let quotes: [[String: JSONValue]]
        let discrepancies: [[String: JSONValue]]
    }

    /// `audit`: one quote per mapped, search-capable keyed provider, then the currency and
    /// price agreement analysis, and the `verified_at` stamp when two prices could be compared.
    func audit(instrumentKey: String, keyType: String) async throws -> AuditResult {
        await stack.loadKeys()
        let rows = try await list(instrumentKey, keyType)
        let mapped = rows.filter { row in
            guard let symbol = row.providerSymbol else { return false }
            return !symbol.isEmpty
        }
        var quotes: [[String: JSONValue]] = []
        for row in mapped {
            guard stack.supports(row.provider, .quote), stack.isKeyed(row.provider) else { continue }
            switch await stack.ask(row.provider, { try await $0.quote?(row.providerSymbol ?? "") }) {
            case .overQuota:
                quotes.append([
                    "provider": .string(row.provider), "skipped": .string("quota"),
                ])
            case .answer(let answer):
                var entry: [String: JSONValue] = ["provider": .string(row.provider)]
                if let currency = answer["currency"] { entry["currency"] = currency.envelopeValue }
                if let price = answer["price"] { entry["price"] = price.envelopeValue }
                quotes.append(entry)
            case .failed(let error):
                quotes.append([
                    "provider": .string(row.provider),
                    "error": .string(failureText(error)),
                ])
            }
        }
        // One price agrees with nothing, so the mapping is not verified and not ok.
        let isCompared = quotes.count { $0["price"]?.doubleValue?.isFinite == true } >= 2
        let discrepancies = Self.analyzeQuotes(quotes)
        // A failed verification stamp fails the audit instead of answering ok with a stale
        // verified_at (Astra audit-102 #75).
        if isCompared { try await markVerified(instrumentKey, keyType) }
        return AuditResult(
            ok: isCompared && discrepancies.isEmpty, quotes: quotes, discrepancies: discrepancies)
    }

    /// `analyzeQuotes`: currency mismatches across the priced quotes, then price outliers
    /// beyond five percent of the median.
    static func analyzeQuotes(_ quotes: [[String: JSONValue]]) -> [[String: JSONValue]] {
        var discrepancies: [[String: JSONValue]] = []
        var priced: [(provider: String, currency: String?, price: Double)] = []
        for quote in quotes {
            guard let price = quote["price"]?.doubleValue, price.isFinite else { continue }
            priced.append((quote["provider"]?.stringValue ?? "", quote["currency"]?.stringValue, price))
        }
        var currencies: [String] = []
        for entry in priced {
            if let currency = entry.currency, !currency.isEmpty, !currencies.contains(currency) {
                currencies.append(currency)
            }
        }
        if currencies.count > 1 {
            discrepancies.append([
                "type": .string("currency_mismatch"),
                "currencies": .array(currencies.map { .string($0) }),
            ])
        }
        if priced.count >= 2 {
            let prices = priced.map(\.price).sorted()
            let median = prices[prices.count / 2]
            if median > 0 {
                for entry in priced {
                    if abs(entry.price - median) / median > auditPriceTolerance {
                        discrepancies.append([
                            "type": .string("price_outlier"),
                            "provider": .string(entry.provider),
                            "price": .double(entry.price),
                            "median": .double(median),
                        ])
                    }
                }
            }
        }
        return discrepancies
    }
}
