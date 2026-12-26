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
            let body = try parseBody(try RequestBody.parseWire(request.body))
            return try await ReportSlots.shared.run {
                try await database.run { session in
                    HandlerResult(data: try generate(session, kind: kind, body: body).envelopeValue)
                }
            }
        }
    }

    // MARK: - The body schema (`reportBodySchema`)

    private static let hslToken = ValidationSchema.checked(
        .string,
        [
            .format("theme token must be an HSL component triple like \"158 62% 32%\"") {
                ReportDocument.isHSLComponents($0)
            }
        ])

    private static let themeSchema: ValidationSchema = .object(
        [
            "primary", "accent", "success", "expense", "surface", "text", "muted", "border", "chart1", "chart2", "chart3",
            "chart4", "chart5", "chart6", "chart7", "chart8",
        ].map { ($0, hslToken.optional) }
            + [("mode", ValidationSchema.enumeration(["light", "dark"]).defaulted(.string("light")))],
        .strip
    ).defaulted(.object(WireObject([("mode", .string("light"))])))

    /// `z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "<field> must be YYYY-MM-DD")`.
    private static func ymd(_ field: String) -> ValidationSchema {
        .checked(.string, [.format("\(field) must be YYYY-MM-DD") { isCalendarDay($0) }])
    }

    /// A `YYYY-MM-DD` that names a real day: 2026-02-31 is refused, not read as March 3
    /// (Astra report 9 #29).
    static func isCalendarDay(_ text: String) -> Bool {
        guard TransactionsArea.isYmdShape(text) else { return false }
        let bytes = Array(text.utf8)
        func number(_ range: Range<Int>) -> Int { range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) } }
        let year = number(0..<4)
        let month = number(5..<7)
        let day = number(8..<10)
        guard (1...12).contains(month), day >= 1 else { return false }
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= lengths[month - 1]
    }

    /// The period's `z.discriminatedUnion("kind", ...)`, defaulting to the last 12 months.
    private static let periodSchema: ValidationSchema = ValidationSchema.transform(.unknown) { value, issues in
        guard case .object(let object)? = value else {
            issues.append(ValidationSchema.invalidType("object", value))
            return value
        }
        let variants: [String: [(String, ValidationSchema)]] = [
            "ytd": [("kind", .literal(.string("ytd")))],
            "rolling": [("kind", .literal(.string("rolling"))), ("months", .number(min: 1, max: 60, int: true))],
            "custom": [("kind", .literal(.string("custom"))), ("from", ymd("from")), ("to", ymd("to"))],
            "year": [("kind", .literal(.string("year"))), ("year", .number(min: 2000, max: 2100, int: true))],
        ]
        guard let kind = object["kind"]?.stringValue, let shape = variants[kind] else {
            issues.append(
                ValidationIssue(
                    path: [.key("kind")],
                    message: "Invalid discriminator value. Expected 'ytd' | 'rolling' | 'custom' | 'year'"))
            return value
        }
        switch ValidationSchema.object(shape, .strip).parse(value) {
        case .success(let parsed):
            // A reversed custom range is refused rather than reported as empty (Astra report 9 #29).
            if let fields = parsed?.objectValue, let from = fields["from"]?.stringValue, let to = fields["to"]?.stringValue,
                from > to
            {
                issues.append(ValidationIssue(path: [.key("to")], message: "to must not be before from"))
            }
            return parsed
        case .failure(let failure):
            issues += failure.issues
            return value
        }
    }.defaulted(.object(WireObject([("kind", .string("rolling")), ("months", .number(12))])))

    private static let int4Id = ValidationSchema.checked(.number, [.int, .positive, .max(2_147_483_647)])
    private static let partnerId = ValidationSchema.enumeration(["A", "B"])

    private static let bodySchema: ValidationSchema = .object(
        [
            (
                "currency",
                ValidationSchema.checked(.string, [.format("currency must be a 3-letter ISO code") { AccountsArea.isCurrencyCode($0) }])
                    .defaulted(.string("EUR"))
            ),
            ("period", periodSchema),
            ("sections", ValidationSchema.arrayOf(.string).defaulted(.array([]))),
            ("theme", themeSchema),
            ("excludedCategoryIds", ValidationSchema.arrayOf(int4Id).defaulted(.array([]))),
            ("excludedRecipientIds", ValidationSchema.arrayOf(int4Id).defaulted(.array([]))),
            (
                "taxProfile",
                ValidationSchema.object(
                    [
                        ("filingStatus", ValidationSchema.string.optional), ("region", ValidationSchema.string.optional),
                        ("taxYear", ValidationSchema.number(int: true).optional),
                    ], .strip
                ).optional
            ),
            (
                "precomputedPIT",
                ValidationSchema.object(
                    [
                        ("taxableIncome", ValidationSchema.number.optional), ("totalTax", ValidationSchema.number.optional),
                        (
                            "brackets",
                            ValidationSchema.arrayOf(
                                .object(
                                    [
                                        ("label", ValidationSchema.string.optional), ("rate", ValidationSchema.number.optional),
                                        ("taxableIncome", ValidationSchema.number.optional), ("taxAmount", ValidationSchema.number.optional),
                                    ], .strip)
                            ).optional
                        ),
                    ], .strip
                ).optional
            ),
            ("household", SettingSchemas.belgianTaxHouseholdV2.optional),
            (
                "precomputedHousehold",
                ValidationSchema.object(
                    [
                        ("assessmentMode", ValidationSchema.enumeration(["single", "separate", "joint"])),
                        ("legalBasis", ValidationSchema.string(max: 200).optional),
                        (
                            "quotient",
                            ValidationSchema.object(
                                [
                                    ("applied", ValidationSchema.boolean), ("transfer", ValidationSchema.number),
                                    ("fromPartnerId", partnerId.optional), ("toPartnerId", partnerId.optional),
                                    ("benefit", ValidationSchema.number),
                                ], .strip
                            ).optional
                        ),
                        (
                            "partners",
                            ValidationSchema.array(
                                .object(
                                    [
                                        ("partnerId", partnerId), ("grossIncome", ValidationSchema.number),
                                        ("taxableIncome", ValidationSchema.number), ("totalPIT", ValidationSchema.number),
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
    static func parseBody(_ body: WireValue?) throws -> WireObject {
        switch bodySchema.parse(body) {
        case .success(let value):
            return value?.objectValue ?? WireObject()
        case .failure(let failure):
            throw BackendHTTPError.validation("Invalid report request: \(failure.message)")
        }
    }

    // MARK: - Generation (`generateReportInner`)

    static func generate(_ session: BackendSession, kind: ReportKind, body: WireObject) throws -> WireValue {
        let currency = body["currency"]?.stringValue ?? "EUR"
        let period = body["period"]
        let sections = (body["sections"]).items.map(\.s)
        let excludedCategoryIds = body["excludedCategoryIds"].items.map { Int($0.n) }
        let excludedRecipientIds = body["excludedRecipientIds"].items.map { Int($0.n) }
        let nowMs = Int(session.currentInstant().ms)
        let context = ReportContext(
            currency: currency, period: ReportPeriod(period), nowMs: nowMs,
            zone: AppTimeZone(zone: session.time.timeZone), localZone: .current)
        let pricesAsOf = kind == .financial ? nil : try ReportData.pricesAsOf(session)

        let selected = ReportDocument.selectedSections(kind, sections)
        let bodyHtml: String
        if selected.isEmpty {
            bodyHtml = ReportDocument.body(kind, sections: sections, data: nil, context: context)
        } else {
            let data: WireValue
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
            WireObject([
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
    private var queue: [(id: Int, waiter: CheckedContinuation<Void, any Error>)] = []
    private var nextId = 0

    /// A slot, or a place in the queue. A queued request that is cancelled leaves the queue at
    /// once and never runs (Astra report 9 #31); before, its waiter had no cancellation handler.
    private func acquire() async throws {
        if active < Self.activeLimit {
            active += 1
            return
        }
        guard queue.count < Self.queuedLimit else {
            throw BackendHTTPError(
                status: 503, code: "APP_ERROR", message: "Report capacity is full. Try again shortly.")
        }
        nextId += 1
        let id = nextId
        // A granted waiter inherits the releasing report's slot, so `active` is unchanged.
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    waiter.resume(throwing: CancellationError())
                } else {
                    queue.append((id, waiter))
                }
            }
        } onCancel: {
            // lint:allow fire-and-forget-task a one-hop removal of this waiter; nothing to cancel
            Task { await self.cancelWaiter(id) }
        }
    }

    /// Drops a cancelled waiter that is still queued; a granted one is past this point.
    private func cancelWaiter(_ id: Int) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: index).waiter.resume(throwing: CancellationError())
    }

    private func release() {
        if queue.isEmpty {
            active -= 1
        } else {
            queue.removeFirst().waiter.resume()
        }
    }

    /// Runs `work` in a slot. The work runs off the actor, so a long report does not hold up
    /// the admission of the next request.
    nonisolated func run<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        do {
            // Cancelled while it waited but granted before the handler ran: give the slot back.
            try Task.checkCancellation()
            let result = try await work()
            await release()
            return result
        } catch {
            await release()
            throw error
        }
    }
}
