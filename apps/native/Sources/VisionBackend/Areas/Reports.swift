import Foundation
import VisionNativeCore

/// `POST /api/reports/{financial|portfolio|tax}` (`routes/reports.ts`): the print-ready report
/// document `{ filename, html, footerTemplate }` the app prints to PDF itself.
enum ReportsArea {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(NativeReportPDFOperation.self) { request in
            let type = request.pathParameters["type"] ?? ""
            guard let kind = ReportKind(rawValue: type) else {
                // Express has no route for any other type: its catch-all 404.
                throw BackendHTTPError.notFound("Not Found: POST /api/reports/\(type)")
            }
            let body = try parseBody(try RequestBody.parseJavaScript(request.body))
            return try await ReportSlots.shared.run {
                try await database.run { session in
                    HandlerResult(data: try generate(session, kind: kind, body: body).envelopeValue)
                }
            }
        }
    }

    // MARK: - The body schema (`reportBodySchema`)

    private static let hslToken = Zod.checked(
        .string,
        [
            .format("theme token must be an HSL component triple like \"158 62% 32%\"") {
                ReportDocument.isHSLComponents($0)
            }
        ])

    private static let themeSchema: Zod = .object(
        [
            "primary", "accent", "success", "expense", "surface", "text", "muted", "border", "chart1", "chart2", "chart3",
            "chart4", "chart5", "chart6", "chart7", "chart8",
        ].map { ($0, hslToken.optional) }
            + [("mode", Zod.enumeration(["light", "dark"]).defaulted(.string("light")))],
        .strip
    ).defaulted(.object(JSObject([("mode", .string("light"))])))

    /// `z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "<field> must be YYYY-MM-DD")`.
    private static func ymd(_ field: String) -> Zod {
        .checked(.string, [.format("\(field) must be YYYY-MM-DD") { TransactionsArea.isYmdShape($0) }])
    }

    /// The period's `z.discriminatedUnion("kind", ...)`, defaulting to the last 12 months.
    private static let periodSchema: Zod = Zod.transform(.unknown) { value, issues in
        guard case .object(let object)? = value else {
            issues.append(Zod.invalidType("object", value))
            return value
        }
        let variants: [String: [(String, Zod)]] = [
            "ytd": [("kind", .literal(.string("ytd")))],
            "rolling": [("kind", .literal(.string("rolling"))), ("months", .number(min: 1, max: 60, int: true))],
            "custom": [("kind", .literal(.string("custom"))), ("from", ymd("from")), ("to", ymd("to"))],
            "year": [("kind", .literal(.string("year"))), ("year", .number(min: 2000, max: 2100, int: true))],
        ]
        guard let kind = object["kind"]?.stringValue, let shape = variants[kind] else {
            issues.append(
                ZodIssue(
                    path: [.key("kind")],
                    message: "Invalid discriminator value. Expected 'ytd' | 'rolling' | 'custom' | 'year'"))
            return value
        }
        switch Zod.object(shape, .strip).parse(value) {
        case .success(let parsed): return parsed
        case .failure(let failure):
            issues += failure.issues
            return value
        }
    }.defaulted(.object(JSObject([("kind", .string("rolling")), ("months", .number(12))])))

    private static let int4Id = Zod.checked(.number, [.int, .positive, .max(2_147_483_647)])
    private static let partnerId = Zod.enumeration(["A", "B"])

    private static let bodySchema: Zod = .object(
        [
            (
                "currency",
                Zod.checked(.string, [.format("currency must be a 3-letter ISO code") { AccountsArea.isCurrencyCode($0) }])
                    .defaulted(.string("EUR"))
            ),
            ("period", periodSchema),
            ("sections", Zod.arrayOf(.string).defaulted(.array([]))),
            ("theme", themeSchema),
            ("excludedCategoryIds", Zod.arrayOf(int4Id).defaulted(.array([]))),
            ("excludedRecipientIds", Zod.arrayOf(int4Id).defaulted(.array([]))),
            (
                "taxProfile",
                Zod.object(
                    [
                        ("filingStatus", Zod.string.optional), ("region", Zod.string.optional),
                        ("taxYear", Zod.number(int: true).optional),
                    ], .strip
                ).optional
            ),
            (
                "precomputedPIT",
                Zod.object(
                    [
                        ("taxableIncome", Zod.number.optional), ("totalTax", Zod.number.optional),
                        (
                            "brackets",
                            Zod.arrayOf(
                                .object(
                                    [
                                        ("label", Zod.string.optional), ("rate", Zod.number.optional),
                                        ("taxableIncome", Zod.number.optional), ("taxAmount", Zod.number.optional),
                                    ], .strip)
                            ).optional
                        ),
                    ], .strip
                ).optional
            ),
            ("household", SettingSchemas.belgianTaxHouseholdV2.optional),
            (
                "precomputedHousehold",
                Zod.object(
                    [
                        ("assessmentMode", Zod.enumeration(["single", "separate", "joint"])),
                        ("legalBasis", Zod.string(max: 200).optional),
                        (
                            "quotient",
                            Zod.object(
                                [
                                    ("applied", Zod.boolean), ("transfer", Zod.number),
                                    ("fromPartnerId", partnerId.optional), ("toPartnerId", partnerId.optional),
                                    ("benefit", Zod.number),
                                ], .strip
                            ).optional
                        ),
                        (
                            "partners",
                            Zod.array(
                                .object(
                                    [
                                        ("partnerId", partnerId), ("grossIncome", Zod.number),
                                        ("taxableIncome", Zod.number), ("totalPIT", Zod.number),
                                    ], .strip),
                                min: 1, max: 2
                            ).check(
                                .refine("partner ids must be unique") { value in
                                    let ids = value.items.map { $0["partnerId"].s }
                                    return Set(ids).count == ids.count
                                })
                        ),
                    ], .strip
                ).optional
            ),
        ], .strip)

    /// `parseReportBody`: the parsed body, or the 400 with every issue.
    static func parseBody(_ body: JSValue?) throws -> JSObject {
        switch bodySchema.parse(body) {
        case .success(let value):
            return value?.objectValue ?? JSObject()
        case .failure(let failure):
            throw BackendHTTPError.validation("Invalid report request: \(failure.message)")
        }
    }

    // MARK: - Generation (`generateReportInner`)

    static func generate(_ session: BackendSession, kind: ReportKind, body: JSObject) throws -> JSValue {
        let currency = body["currency"]?.stringValue ?? "EUR"
        let period = body["period"]
        let sections = (body["sections"]).items.map(\.s)
        let excludedCategoryIds = body["excludedCategoryIds"].items.map { Int($0.n) }
        let excludedRecipientIds = body["excludedRecipientIds"].items.map { Int($0.n) }
        let nowMs = Int(session.currentInstant().ms)
        let context = ReportContext(
            currency: currency, period: ReportPeriod(period), nowMs: nowMs,
            zone: AppTimeZone(zone: session.time.timeZone), localZone: .current)
        let pricesAsOf = kind == .financial ? nil : ReportData.pricesAsOf(session)

        let selected = ReportDocument.selectedSections(kind, sections)
        let bodyHtml: String
        if selected.isEmpty {
            bodyHtml = ReportDocument.body(kind, sections: sections, data: nil, context: context)
        } else {
            let data: JSValue
            switch kind {
            case .financial:
                data = try ReportData.financial(
                    session, currency: currency, period: period, sections: selected,
                    excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)
            case .portfolio:
                data = try ReportData.portfolio(session, currency: currency, period: period, sections: selected)
            case .tax:
                data = try ReportData.tax(session, currency: currency, period: period, body: body)
            }
            bodyHtml = ReportDocument.body(kind, sections: sections, data: data, context: context)
        }
        let document = ReportDocument.assemble(
            ReportDocument.Request(
                kind: kind, context: context, theme: body["theme"], generatedAtMs: nowMs, pricesAsOf: pricesAsOf,
                excludedCategoryCount: excludedCategoryIds.count, excludedRecipientCount: excludedRecipientIds.count),
            body: bodyHtml)
        return .object(
            JSObject([
                ("filename", .string(document.filename)), ("html", .string(document.html)),
                ("footerTemplate", .string(document.footerTemplate)),
            ]))
    }
}

/// `withReportSlot` (`reportConcurrency.ts`): two reports build at once, eight more wait in
/// order, and any further request is turned away with a 503 before it reads anything.
actor ReportSlots {
    static let shared = ReportSlots()
    static let activeLimit = 2
    static let queuedLimit = 8

    private var active = 0
    private var queue: [CheckedContinuation<Void, Never>] = []

    private func acquire() async throws {
        if active < Self.activeLimit {
            active += 1
            return
        }
        guard queue.count < Self.queuedLimit else {
            throw BackendHTTPError(
                status: 503, code: "APP_ERROR", message: "Report capacity is full. Try again shortly.")
        }
        // A granted waiter inherits the releasing report's slot, so `active` is unchanged.
        await withCheckedContinuation { queue.append($0) }
    }

    private func release() {
        if queue.isEmpty {
            active -= 1
        } else {
            queue.removeFirst().resume()
        }
    }

    /// Runs `work` in a slot. The work runs off the actor, so a long report does not hold up
    /// the admission of the next request.
    nonisolated func run<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        do {
            let result = try await work()
            await release()
            return result
        } catch {
            await release()
            throw error
        }
    }
}
