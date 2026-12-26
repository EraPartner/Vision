public import Foundation
public import VisionNativeCore

/// The native research service of ADR-275: the research screens' `ResearchService`,
/// `ForecastService`, `ResearchChartBuilderService` and `DossiersService` served from the
/// in-process research, market, watchlist, mappings, prices, investments and dossier
/// areas, sharing the routes' research stack and provider fetchers — Swift values in and
/// out, `DomainError` failures, no envelope, no path, no status. The reads take their
/// typed options directly and the dynamic bodies cross as values (ADR-276); the wire
/// parses stay on the parity envelope.
public struct BackendResearchService: Sendable, ResearchService, ForecastService,
    ResearchChartBuilderService, DossiersService {
    let scope: ServiceScope
    private let caches: BackendResponseCaches
    private let stack: ResearchStack
    private let mappings: ResearchMappingService
    private let market: MarketLookupService
    private let prices: PricesService
    private let quotes: QuoteRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        caches = dependencies.caches
        stack = dependencies.research
        mappings = ResearchMappingService(database: dependencies.database, stack: dependencies.research)
        market = dependencies.market
        prices = dependencies.prices
        quotes = dependencies.quotes
    }

    // MARK: - ResearchService

    public func researchSearch(query: String) async throws -> ResearchSnapshot<ResearchSearchData> {
        try await perform {
            let result = try await respond(
                await stack.fetch(.search, symbol: query), empty: ResearchReadsArea.emptySearch)
            return try Self.snapshot(result, ResearchSearchData.self)
        }
    }

    public func marketSearch(query: String) async throws -> ResearchSearchData {
        try await perform {
            if query.isEmpty { return try ResearchReadsArea.emptySearch.decode(ResearchSearchData.self) }
            return try JSONValue.object(await market.searchSymbols(query)).decode(ResearchSearchData.self)
        }
    }

    public func marketQuotes(symbols: [String], detail: String) async throws -> [ResearchQuote] {
        try await perform {
            guard !symbols.isEmpty else { throw DomainError.validation("symbols parameter required") }
            let basic = TextWhitespace.trim(detail) == MarketLookupArea.basicDetail
            let list = symbols
                .map { TextWhitespace.trim($0) }
                .filter { !$0.isEmpty }
            let quotes = await market.getQuotes(list, basic: basic, nativeObservations: true)
            let items = try JSONValue.object(quotes).decode(ItemsCollection<ResearchQuote>.self).items
            if items.isEmpty { try await explainUnavailable() }
            return items
        }
    }

    public func marketChart(symbol: String, range: String, interval: String) async throws -> ResearchChartData {
        try await perform {
            guard !symbol.isEmpty else { throw DomainError.validation("symbol parameter required") }
            do {
                let chart = try await market.getChart(symbol, range: range, interval: interval)
                return try JSONValue.object(chart).decode(ResearchChartData.self)
            } catch let blocked as NetworkBlockedError {
                throw blocked
            } catch {
                throw MarketLookupArea.upstreamError("Market chart unavailable")
            }
        }
    }

    public func marketNews(symbols: [String], count: Int) async throws -> [ResearchNewsArticle] {
        try await perform {
            let news = await market.getNews(
                symbols.isEmpty ? "" : symbols.joined(separator: ","), count: String(count))
            let items = try JSONValue.object(news).decode(ItemsCollection<ResearchNewsArticle>.self).items
            if items.isEmpty { try await explainUnavailable() }
            return items
        }
    }

    public func researchChart(symbol: String, range: String, assetClass: String?, provider: String?) async throws
        -> ResearchSnapshot<ResearchChartData>
    {
        try await perform {
            let result = try await respond(
                await stack.fetch(
                    .chart, symbol: symbol, assetClass: assetClass,
                    range: range.isEmpty ? "1mo" : range, provider: provider),
                empty: ResearchReadsArea.emptyChart)
            return try Self.snapshot(result, ResearchChartData.self)
        }
    }

    public func researchScorecard(symbol: String, assetClass: String?) async throws -> ResearchSnapshot<
        ResearchScorecardData?
    > {
        try await perform {
            let fetched = try await stack.fetchFundamentals(symbol: symbol, assetClass: assetClass)
            if fetched.source == .unavailable {
                try await explainUnavailable()
                return .init(data: nil, meta: .init(raw: Self.snapshotMeta(["provider": .null, "source": .string(
                    ResearchStack.Source.unavailable.rawValue)])))
            }
            let fundamentals = fetched.data ?? .null
            let scorecard = FundamentalsScorecard.scorecard(fundamentals.objectValue)
            let result = HandlerResult(
                data: .object([
                    "symbol": .string(symbol),
                    "fundamentals": fundamentals.envelopeValue,
                    "scorecard": WireValue.object(scorecard).envelopeValue,
                ]),
                meta: [
                    "provider": fetched.provider.map(JSONValue.string) ?? .null,
                    "source": .string(fetched.source.rawValue),
                ])
            return try Self.snapshot(result, ResearchScorecardData?.self)
        }
    }

    public func researchAnalyst(symbol: String) async throws -> ResearchSnapshot<ResearchAnalystData?> {
        try await perform {
            let result = try await respond(
                await stack.fetch(.analyst, symbol: symbol, assetClass: nil), empty: nil)
            return try Self.snapshot(result, ResearchAnalystData?.self)
        }
    }

    public func researchNews(symbol: String) async throws -> ResearchSnapshot<ResearchNewsData> {
        try await perform {
            let result = try await respond(
                await stack.fetch(.news, symbol: symbol), empty: ResearchReadsArea.emptyNews)
            return try Self.snapshot(result, ResearchNewsData.self)
        }
    }

    public func researchRatesToEur() async throws -> [CurrencyCode: Decimal] {
        try await perform {
            let listed = try await run { session in try ExchangeRatesArea.list(session) }
            let rates = try listed.body.envelopeValue.decode(OpenAPI.ExchangeRates.self)
            var result: [CurrencyCode: Decimal] = [.eur: 1]
            for rate in rates.rates where rate.rateToEur > 0 { result[rate.currency] = rate.rateToEur }
            return result
        }
    }

    public func researchWatchlist() async throws -> ResearchWatchlistPage {
        // The screen has no paging, so it gets every entry: a 51st item no longer hides the
        // oldest one (Astra report 11 #13).
        try await call { session in
            var items: [JSONValue] = []
            var total = 0
            repeat {
                let page = PageParams(
                    limit: IntegralDouble(value: 5000), offset: IntegralDouble(value: Double(items.count)))
                let data = try WatchlistArea.list(session, assetClass: nil, page: page).data
                let batch = data["items"]?.arrayValue ?? []
                total = data["total"]?.intValue ?? 0
                items += batch
                if batch.isEmpty { break }
            } while items.count < total
            return try JSONValue.object([
                "items": .array(items), "total": .int(items.count), "limit": .int(items.count), "offset": .int(0),
            ]).decode(ResearchWatchlistPage.self)
        }
    }

    public func researchCreateWatchlist(_ input: TaxValue) async throws -> ResearchWatchlistItem {
        try await call { session in
            return try WatchlistArea.create(session, try WatchlistArea.parseCreate(WireValue(input)))
                .data.decode(ResearchWatchlistItem.self)
        }
    }

    public func researchUpdateWatchlist(id: WatchlistItemID, input: TaxValue) async throws -> ResearchWatchlistItem {
        try await call { session in
            return try WatchlistArea.update(
                session, id: id.rawValue, input: try WatchlistArea.parseUpdate(WireValue(input))
            ).data.decode(ResearchWatchlistItem.self)
        }
    }

    public func researchDeleteWatchlist(id: WatchlistItemID) async throws {
        try await call { session in
            _ = try WatchlistArea.delete(session, id: id.rawValue)
        }
    }

    public func researchInvestments() async throws -> [PortfolioInvestment] {
        try await call { session in
            let options = InvestmentsArea.ListOptions(
                limit: IntegralDouble.clamped("500", min: 1, max: 1000, fallback: 200),
                offset: IntegralDouble.clamped(nil, min: 0, fallback: 0),
                assetClass: nil, active: false)
            return try InvestmentsArea.list(session, options, caches: caches).data
                .decode(ItemsCollection<PortfolioInvestment>.self).items
        }
    }

    public func researchPortfolioSummary(currency: CurrencyCode) async throws -> PortfolioSummaryData {
        try await call { session in
            try InfoFiguresArea.portfolioSummary(session, target: currency.rawValue, all: false, caches: caches)
                .data.decode(PortfolioSummaryData.self)
        }
    }

    public func researchPriceHistory(id: InvestmentID, fromMs: Decimal, dbOnly: Bool) async throws
        -> ResearchPriceHistoryData
    {
        try await perform {
            let result = try await PricesArea.history(
                id: id, from: NSDecimalNumber(decimal: fromMs).doubleValue, to: nil, dbOnly: dbOnly,
                database: database, service: prices)
            return try result.data.decode(ResearchPriceHistoryData.self)
        }
    }

    public func researchMappings(instrumentKey: String, keyType: String) async throws -> ResearchSnapshot<
        ResearchMappingsData
    > {
        try await perform {
            let rows = try await mappings.list(
                instrumentKey, try ResearchMappingsArea.keyType(keyType))
            let result = HandlerResult(data: .object([
                "items": .array(rows.map { .object($0.json) }),
                "total": .double(Double(rows.count)),
            ]))
            return try Self.snapshot(result, ResearchMappingsData.self)
        }
    }

    public func researchResolveMappings(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchMappingResolveData> {
        try await perform {
            let fields = ResearchMappingsArea.bodyFields(WireValue(input))
            let instrumentKey = try ResearchMappingsArea.requiredInstrumentKey(fields?["instrument_key"])
            let keyType = try ResearchMappingsArea.keyType(try ResearchMappingsArea.single(fields?["key_type"]))
            let query = try ResearchMappingsArea.requiredQuery(fields?["query"])
            let investmentId = try ResearchMappingsArea.optionalInvestmentId(fields?["investment_id"])
            let assetClass = ResearchMappingsArea.orNil(try ResearchMappingsArea.single(fields?["asset_class"]))
            let result = try await mappings.resolve(
                instrumentKey: instrumentKey, keyType: keyType, assetClass: assetClass,
                query: query, investmentId: investmentId)
            let answer = HandlerResult(data: .object([
                "instrument_key": .string(result.instrumentKey),
                "key_type": .string(result.keyType),
                "proposals": .array(result.proposals.map { .object($0) }),
                "existing": .array(result.existing.map { .object($0.json) }),
            ]))
            return try Self.snapshot(answer, ResearchMappingResolveData.self)
        }
    }

    public func researchSaveMappings(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchMappingsData> {
        try await perform {
            let fields = ResearchMappingsArea.bodyFields(WireValue(input))
            let instrumentKey = try ResearchMappingsArea.requiredInstrumentKey(fields?["instrument_key"])
            let keyType = try ResearchMappingsArea.keyType(try ResearchMappingsArea.single(fields?["key_type"]))
            let saved = try await mappings.save(
                instrumentKey: instrumentKey, keyType: keyType,
                mappings: try ResearchMappingsArea.mappings(fields?["mappings"]))
            let answer = HandlerResult(data: .object([
                "items": .array(saved.map { .object($0.json) }),
                "total": .double(Double(saved.count)),
            ]))
            return try Self.snapshot(answer, ResearchMappingsData.self)
        }
    }

    public func researchDeleteMapping(id: InstrumentProviderMappingID) async throws {
        try await perform {
            _ = try await mappings.remove(Int(id.rawValue))
        }
    }

    public func researchAuditMappings(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchMappingAuditData> {
        try await perform {
            let fields = ResearchMappingsArea.bodyFields(WireValue(input))
            let instrumentKey = try ResearchMappingsArea.requiredInstrumentKey(fields?["instrument_key"])
            let keyType = try ResearchMappingsArea.keyType(try ResearchMappingsArea.single(fields?["key_type"]))
            let result = try await mappings.audit(instrumentKey: instrumentKey, keyType: keyType)
            let answer = HandlerResult(data: .object([
                "ok": .bool(result.ok),
                "quotes": .array(result.quotes.map { .object($0) }),
                "discrepancies": .array(result.discrepancies.map { .object($0) }),
            ]))
            return try Self.snapshot(answer, ResearchMappingAuditData.self)
        }
    }

    public func researchCreateInvestment(_ input: TaxValue) async throws -> PortfolioInvestment {
        try await call { session in
            let body = try InvestmentWrites.parseBody(WireValue(input))
            guard case .object(let fields)? = body else {
                // `const { name, asset_class } = body` over an undefined body.
                throw UnhandledJSError("Cannot destructure property 'name' of 'body' as it is undefined.")
            }
            guard InvestmentWrites.isTruthy(fields["name"]), InvestmentWrites.isTruthy(fields["asset_class"]) else {
                throw BackendHTTPError.validation("name and asset_class are required")
            }
            try InvestmentWrites.validateProviderUrls(fields)
            return try InvestmentWrites.create(session, fields).data.decode(PortfolioInvestment.self)
        }
    }

    public func researchCreateTransaction(investmentId: InvestmentID, input: TaxValue) async throws
        -> PortfolioTransaction
    {
        let result: PortfolioTransaction = try await call { session in
            return try PortfolioTransactionsArea.create(
                session, investmentId.rawValue, WireValue(input)
            ).data.decode(PortfolioTransaction.self)
        }
        quotes.schedule(investment: Int(investmentId.rawValue))
        return result
    }

    /// Runs in the app from the Swift port of the shared TypeScript (`ResearchPresentation`);
    /// there is no `/api/research/presentation` endpoint.
    public func researchPresentation(_ input: TaxValue) async throws -> TaxValue {
        try await perform {
            try ResearchPresentation.compute(input)
        }
    }

    // MARK: - ForecastService

    public func researchPortfolioForecast(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchForecastData> {
        try await perform {
            let parsed = try ResearchForecastArea.input(WireValue(ResearchForecastWire.body(input)))
            let body = try await ResearchForecastArea.run(parsed, stack: stack)
            return try Self.snapshot(
                HandlerResult(data: WireValue.object(body).envelopeValue), ResearchForecastData.self)
        }
    }

    // MARK: - ResearchChartBuilderService

    public func researchMacroSearch(query: String) async throws -> ResearchSnapshot<ResearchMacroSearchData> {
        try await perform {
            guard !query.isEmpty else {
                return .init(
                    data: try JSONValue.object(["items": .array([])]).decode(ResearchMacroSearchData.self),
                    meta: .init(raw: Self.snapshotMeta(["provider": .null, "source": .string(
                        ResearchStack.Source.live.rawValue)])))
            }
            let result = await stack.searchMacro(query)
            let answer = HandlerResult(
                data: .object(["items": .array(result.items.map { $0.envelopeValue })]),
                meta: ["provider": .null, "source": .string(result.source.rawValue)])
            return try Self.snapshot(answer, ResearchMacroSearchData.self)
        }
    }

    public func researchMacroSeries(
        provider: String, seriesId: String, range: String  // lint:allow raw-id macro data series code of the research provider, not a stored entity
    ) async throws -> ResearchSnapshot<ResearchMacroSeriesData> {
        try await perform {
            guard MacroCatalog.providers.contains(provider) else {
                throw DomainError.validation(ResearchMacroArea.providerMessage)
            }
            guard MacroCatalog.isValidSeriesId(provider, seriesId) else {
                throw DomainError.validation(ResearchMacroArea.seriesIdMessage)
            }
            let result = await stack.fetchMacroSeries(provider: provider, seriesId: seriesId, range: range.isEmpty ? "5y" : range)
            if result.source == .unavailable { try await explainUnavailable() }
            let data =
                result.source == .unavailable
                ? JSONValue.object([
                    "provider": .string(provider),
                    "seriesId": .string(seriesId),
                    "title": .string(seriesId),
                    "points": .array([]),
                ])
                : (result.data.map { $0.envelopeValue } ?? .null)
            let answer = HandlerResult(
                data: data,
                meta: [
                    "provider": result.provider.map(JSONValue.string) ?? .string(provider),
                    "source": .string(result.source.rawValue),
                ])
            return try Self.snapshot(answer, ResearchMacroSeriesData.self)
        }
    }

    // MARK: - DossiersService

    public func listDossiers(offset: Int) async throws -> ResearchDossierListPage {
        try await call { session in
            let page = (limit: 500, offset: offset)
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
                try session.row("SELECT CAST(count(*) AS TEXT) AS count FROM research_dossiers"), "dossier count")
            return try HandlerResult(
                data: .object([
                    "items": .array(items), "total": .int(total),
                    "limit": .int(page.limit), "offset": .int(page.offset),
                ])).data.decode(ResearchDossierListPage.self)
        }
    }

    public func getDossier(id: ResearchDossierID) async throws -> ResearchDossier {
        try await call { session in
            try HandlerResult(data: .object(try ResearchDossiersArea.hydrate(
                session, try ResearchDossiersArea.getRow(session, id: id.rawValue)
            ))).data.decode(ResearchDossier.self)
        }
    }

    public func createDossier(_ content: ResearchDossierContent) async throws -> ResearchDossier {
        try await call { session in
            var normalized = try ResearchDossiersArea.normalizeContent(WireValue(content.payload))
            let id = ResearchDossiersArea.randomUUID()
            let created = try session.transaction { () throws -> SQLRow in
                try ResearchDossiersArea.validateDocuments(&normalized, previous: nil, session)
                let entries = try ResearchDossiersArea.resolvedLinks(normalized, session)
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
                            .text(normalized["workspace"]?.stringValue ?? ""),
                            .text(normalized["title"]?.stringValue ?? ""),
                            .text(WireValue.object(normalized).jsonText),
                        ])
                else {
                    throw SQLRowDecodingError(column: "research_dossiers", problem: "the insert returned no row")
                }
                try session.write(
                    """
                    INSERT INTO research_dossier_versions
                      (dossier_id, version, snapshot_json, created_at)
                    VALUES (?, 1, vision_jsonb(?), now())
                    """,
                    [.text(id), .text(WireValue.object(normalized).jsonText)])
                try ResearchDossiersArea.replaceLinks(session, dossier: id, entries: entries)
                return inserted
            }
            return try HandlerResult(data: .object(try ResearchDossiersArea.hydrate(session, created)))
                .data.decode(ResearchDossier.self)
        }
    }

    public func updateDossier(id: ResearchDossierID, content: ResearchDossierContent, expectedVersion: Int) async throws
        -> ResearchDossier
    {
        var body = content.payload
        body["expectedVersion"] = .number(Decimal(expectedVersion))
        let payload = body
        return try await call { session in
            guard var parsed = try ResearchDossiersArea.parse(
                ResearchDossiersArea.updateSchema, WireValue(payload)
            )?.objectValue else {
                throw ResearchDossiersArea.invalidDossier(
                    "body: Invalid input: expected object, received undefined")
            }
            guard let expected = ResearchDossiersArea.number(parsed["expectedVersion"]) else {
                throw ResearchDossiersArea.invalidDossier(
                    "expectedVersion: Invalid input: expected number, received undefined")
            }
            parsed["expectedVersion"] = nil
            var normalized = try ResearchDossiersArea.normalizeContent(.object(parsed))
            return try HandlerResult(
                data: .object(
                    try ResearchDossiersArea.writeVersion(
                        session, id: id.rawValue, expectedVersion: Int(expected), content: &normalized))
            ).data.decode(ResearchDossier.self)
        }
    }

    public func deleteDossier(id: ResearchDossierID) async throws {
        try await call { session in
            let deleted = try session.row(
                "DELETE FROM research_dossiers WHERE id = ? RETURNING id", [.text(id.rawValue)])
            guard deleted != nil else { throw ResearchDossiersArea.notFound }
        }
    }

    public func dossierVersions(id: ResearchDossierID) async throws -> [ResearchDossierVersion] {
        try await call { session in
            _ = try ResearchDossiersArea.getRow(session, id: id.rawValue)
            return try HandlerResult(
                data: .object([
                    "items": .array(try ResearchDossiersArea.versions(session, dossier: id.rawValue))
                ])).data.decode(DossierVersionsCollection.self).items
        }
    }

    public func restoreDossier(id: ResearchDossierID, version: Int, expectedVersion: Int) async throws
        -> ResearchDossier
    {
        try await call { session in
            let parsed = try ResearchDossiersArea.parse(
                ValidationSchema.strictObject([("version", ResearchDossiersArea.positiveInt), ("expectedVersion", ResearchDossiersArea.positiveInt)]),
                WireValue(TaxValue.object([
                    "version": .number(Decimal(version)),
                    "expectedVersion": .number(Decimal(expectedVersion)),
                ])))
            guard let object = parsed?.objectValue,
                let version = ResearchDossiersArea.number(object["version"]),
                let expected = ResearchDossiersArea.number(object["expectedVersion"])
            else {
                throw ResearchDossiersArea.invalidDossier(
                    "expectedVersion: Invalid input: expected number, received undefined")
            }
            guard
                let snapshot = try session.row(
                    """
                    SELECT snapshot_json FROM research_dossier_versions
                    WHERE dossier_id = ? AND version = ?
                    """,
                    [.text(id.rawValue), .integer(Int64(version))])
            else { throw ResearchDossiersArea.versionNotFound }
            var content = try ResearchDossiersArea.normalizeContent(
                WireValue.parse(try snapshot.text("snapshot_json")))
            return try HandlerResult(
                data: .object(
                    try ResearchDossiersArea.writeVersion(
                        session, id: id.rawValue, expectedVersion: Int(expected), content: &content))
            ).data.decode(ResearchDossier.self)
        }
    }

    public func exportDossiers(id: ResearchDossierID?) async throws -> ResearchDossierExport {
        try await call { session in
            if let id {
                let item = try ResearchDossiersArea.exportItem(
                    session, row: try ResearchDossiersArea.getRow(session, id: id.rawValue))
                return try HandlerResult(
                    data: .object([
                        "schemaVersion": .int(1),
                        "exportedAt": .string(AnalysisFinancialDatasets.nowISO(session)),
                        "dossiers": .array([.object(item)]),
                    ])).data.decode(ResearchDossierExport.self)
            }
            let rows = try session.rows(
                """
                SELECT id, version, workspace, title, content_json, created_at, updated_at
                FROM research_dossiers ORDER BY created_at, id
                """)
            let dossiers = try rows.map { row in
                JSONValue.object(try ResearchDossiersArea.exportItem(session, row: row))
            }
            return try HandlerResult(
                data: .object([
                    "schemaVersion": .int(1),
                    "exportedAt": .string(AnalysisFinancialDatasets.nowISO(session)),
                    "dossiers": .array(dossiers),
                ])).data.decode(ResearchDossierExport.self)
        }
    }

    public func dossierCategories() async throws -> [ResearchDossierPickerItem<CategoryID>] {
        try await perform {
            let raw = try await run { session in
                try CategoriesArea.tree(session).data.decode(TaxValue.self)
            }
            return try Self.pickerRows(raw).map { row in
                .init(
                    id: CategoryID(try ResearchDecode.count(row["id"])),
                    label: try ResearchDecode.required(row["path"], [String].self).joined(separator: " / "))
            }
        }
    }

    public func dossierInvestments() async throws -> [ResearchDossierPickerItem<InvestmentID>] {
        try await perform {
            let raw = try await run { session in
                let options = InvestmentsArea.ListOptions(
                    limit: IntegralDouble.clamped("1000", min: 1, max: 1000, fallback: 200),
                    offset: IntegralDouble.clamped(nil, min: 0, fallback: 0),
                    assetClass: nil, active: true)
                return try InvestmentsArea.list(session, options).data.decode(TaxValue.self)
            }
            return try Self.pickerRows(raw).map {
                .init(id: InvestmentID(try ResearchDecode.count($0["id"])), label: try ResearchDecode.string($0["name"]))
            }
        }
    }

    public func dossierAnalyses() async throws -> [ResearchDossierPickerItem<SavedAnalysisID>] {
        try await perform {
            let raw = try await run { session in
                try SavedAnalysesArea.list(session, workspace: nil).data.decode(TaxValue.self)
            }
            return try Self.pickerRows(raw).map {
                .init(id: SavedAnalysisID(try ResearchDecode.string($0["id"])), label: try ResearchDecode.string($0["name"]))
            }
        }
    }

    public func dossierDocuments() async throws -> [ResearchDossierDocument] {
        try await call { session in
            let rows = try AiResearchDocumentRepository.listDocuments(session)
            return try HandlerResult(
                data: .object([
                    "items": .array(try rows.map { try AiResearchDocumentRepository.documentJSON($0) }),
                    "total": .int(rows.count),
                ])).data.decode(DossierDocumentsCollection.self).items
        }
    }

    // MARK: - The seam's helpers

    /// Nothing came back. When the Privacy settings are the reason, this throws it, so the screen
    /// names the switch instead of showing an empty state.
    private func explainUnavailable() async throws {
        try await stack.network.preflight()
    }

    /// `respond`: the envelope with the provenance meta; an unavailable fetch answers the
    /// type's stable empty shape (the analyst's is the `undefined` that becomes `null`).
    private func respond(_ result: ResearchStack.FetchResult, empty: JSONValue?) async throws -> HandlerResult {
        if result.source == .unavailable { try await explainUnavailable() }
        let data =
            result.source == .unavailable
            ? (empty ?? .null)
            : (result.data.map { $0.envelopeValue } ?? .null)
        return HandlerResult(
            data: data,
            meta: [
                "provider": result.provider.map(JSONValue.string) ?? .null,
                "source": .string(result.source.rawValue),
            ])
    }

    private static func snapshotMeta(_ meta: [String: JSONValue]) -> JSONValue {
        JSONValue.object(meta)
    }

    private static func snapshot<Value: Decodable & Sendable>(
        _ result: HandlerResult, _ type: Value.Type
    ) throws -> ResearchSnapshot<Value> {
        .init(data: try result.data.decode(Value.self), meta: .init(raw: snapshotMeta(result.meta)))
    }

    private static func pickerRows(_ raw: TaxValue) throws -> [TaxValue] {
        guard let rows = raw["items"]?.arrayValue else {
            throw ResearchDecode.failure("Invalid dossier picker collection")
        }
        return rows
    }
}

private struct ItemsCollection<Value: Decodable & Sendable>: Decodable, Sendable {
    let items: [Value]
}

private struct DossierVersionsCollection: Decodable, Sendable {
    let items: [ResearchDossierVersion]
}

private struct DossierDocumentsCollection: Decodable, Sendable {
    let items: [ResearchDossierDocument]
}
