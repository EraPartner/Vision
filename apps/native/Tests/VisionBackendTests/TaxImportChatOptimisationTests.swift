import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The tax, import and assistant items of the December 2026 performance audit
/// (consolidated-95): the shorter paths answer as the longer ones did.
@Suite struct TaxImportChatOptimisationTests {
    typealias R4 = AstraReport4BackendTests

    private static func database(_ seed: [String]) throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let now = Int64(PriceHistory.noon("2026-01-15"))
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime, wall: { SQLTimestamps.Instant(ms: now) })
    }

    private static func setting(_ key: String, _ json: String) -> String {
        "INSERT INTO user_settings (key, value, updated_at) VALUES ('\(key)', vision_jsonb('\(json)'), \(R4.stamp))"
    }

    // MARK: - Tax

    /// #92: the tax reads take only their own settings, with the same values and baselines.
    @Test func theTaxReadsTakeOnlyTheirSettings() async throws {
        let database = try Self.database([
            Self.setting("belgian_tax_profile", #"{"grossAnnualIncome":60000,"profileConfigured":true}"#),
            Self.setting("portfolio_tax_adjustments_v1", "{}"), Self.setting("theme", #""dark""#),
        ])
        try await database.run { session in
            let all = try #require(try SettingsArea.list(session, withBaselines: true).objectValue)
            let (settings, expected) = try BelgianTaxArea.settingsWithBaselines(session)
            #expect(settings.entries.map { $0.0 } == ["belgian_tax_profile", "portfolio_tax_adjustments_v1"])
            for (key, value) in settings.entries {
                #expect(value == all["settings"]?.objectValue?[key])
                #expect(expected[key] == all["expected"]?.objectValue?[key])
            }
            let full = try HouseholdTaxSettings.overview(
                settings: try #require(all["settings"]?.objectValue),
                expected: try #require(all["expected"]?.objectValue), requestedYear: 2025)
            #expect(try BelgianTaxArea.taxOverview(session, year: 2025) == full.envelopeValue)
        }
    }

    /// #90: without income categories the dashboard never reads the category pivot.
    @Test func thePivotIsReadOnlyForIncomeCategories() throws {
        func overview(_ categories: String) throws -> WireObject {
            let profile = #"{"grossAnnualIncome":60000,"profileConfigured":true,"taxIncomeCategoryIds":\#(categories)}"#
            let settings = WireObject([("belgian_tax_profile", try #require(WireValue.parse(profile)))])
            return try #require(
                try HouseholdTaxSettings.overview(settings: settings, expected: WireObject(), requestedYear: 2025)
                    .objectValue)
        }
        let pivot = try #require(
            WireValue.parse(
                #"{"categoryPivot":{"2025-03":[{"categoryId":7,"categoryPathIds":[7],"income":900}]},"#
                    + #""unconverted_count":2,"unconverted_currencies":["XYZ"]}"#)?.objectValue)
        func dashboard(_ overview: WireObject, _ pivot: WireObject) throws -> WireValue {
            try BelgianTaxDashboard.build(
                overview: overview, months: [], pivot: pivot, investments: [], convert: { amount, _ in amount },
                currency: "EUR", monthlyUnconverted: (count: 0, currencies: []), endDate: "2025-12-31")
        }
        let without = try overview("[]")
        #expect(try !BelgianTaxDashboard.readsPivot(overview: without))
        #expect(try dashboard(without, pivot) == dashboard(without, WireObject()))
        let with = try overview("[7]")
        #expect(try BelgianTaxDashboard.readsPivot(overview: with))
        #expect(try dashboard(with, pivot) != dashboard(with, WireObject()))
    }

    // MARK: - Import

    /// #23: exact names win, then the best similarity above 0.7, then the lowest id.
    @Test func recipientsMatchAsTheFullComparisonDid() async throws {
        let stored = [
            "ALBERT HEIJN AMSTERDAM", "ALBERT HEIJN AMSTERDAN", "DELHAIZE", "DELHAIZE BRUSSELS", "COLRUYT GROUP",
            "ALBERT HEIJN ANTWERPEN", "NV SPAR", "X",
        ]
        let rows = stored.enumerated().map { index, name in
            "(\(index + 1), '\(name)', '\(name)', \(R4.stamp), \(R4.stamp))"
        }
        let database = try Self.database([
            "INSERT INTO recipients (id, name, normalized_name, created_at, updated_at) VALUES "
                + rows.joined(separator: ", ")
        ])
        let names = [
            "Delhaize", "Albert Heijn Amsterdam 1", "albert heijn amsterda", "Colruyt Groups", "Delhaize Brussel",
            "Unknown shop", "X", "", "Spar NV", "ALBERT HEIJN",
        ]
        let found = try await database.run { try ImportUploadsArea.findBestRecipientMatches($0, names) }
        for name in names {
            let wanted = RecipientText.normalizeForMatching(name)
            var expected: (id: Int, similarity: Double)?
            if let exact = stored.firstIndex(of: wanted) {
                expected = (exact + 1, 1)
            } else {
                for (index, other) in stored.enumerated() {
                    let similarity = SQLText.similarity(other, wanted)
                    guard similarity >= SQLText.float4Value(0.7) else { continue }
                    if similarity > expected?.similarity ?? 0 { expected = (index + 1, similarity) }
                }
            }
            #expect(found[name].map { Int($0.recipientId) } == expected?.id, "\(name)")
            #expect(found[name]?.similarity == expected?.similarity, "\(name)")
            #expect((found[name]?.exact ?? false) == stored.contains(wanted), "\(name)")
        }
        #expect(found["Delhaize"]?.exact == true && found["Albert Heijn Amsterdam 1"]?.exact == false)
    }

    // MARK: - Forecast

    /// #34: opening the rolling diagnostics adds the backtest to the same forecast.
    @Test func rollingDiagnosticsReuseTheForecast() async throws {
        let seed = (1...12).map { month in
            R4.transaction(
                id: month, date: String(format: "2025-%02d-05", month), amount: "-\(month * 10)", account: 1)
        }
        let database = try Self.database([R4.recipients, R4.account(1)] + seed)
        try await database.run { session in
            let caches = BackendResponseCaches()
            var options = CashflowForecast.RollingOptions()
            options.daysBack = 30
            options.daysForward = 30
            let shown = try CashflowForecast.computeRolling(session, options: options, caches: caches).payload
            options.includeBacktest = true
            let shared = try CashflowForecast.computeRolling(session, options: options, caches: caches).payload
            let separate = try CashflowForecast.computeRolling(session, options: options).payload
            #expect(shared == separate)
            #expect(shared["methods"] == shown["methods"] && shared["diagnostics"] != .null)
            // A new row is a new forecast.
            _ = try session.write(R4.transaction(id: 90, date: "2026-01-10", amount: "-500", account: 1), [])
            let after = try CashflowForecast.computeRolling(session, options: options, caches: caches).payload
            let fresh = try CashflowForecast.computeRolling(session, options: options).payload
            #expect(after == fresh && after["actual"] != shared["actual"])
        }
    }

    // MARK: - Planned payments

    /// #82: one read answers every execution as the single lookups do.
    @Test func manyTransactionsAnswerAsSingleLookups() async throws {
        let database = try Self.database([
            R4.recipients, R4.account(1),
            R4.transaction(id: 1, date: "2025-03-01", amount: "-20", account: 1),
            R4.transaction(id: 2, date: "2025-03-02", amount: "-75", account: 1),
            R4.transaction(id: 3, date: "2025-03-03", amount: "-30", account: 1, active: false),
        ])
        let service = BackendPlannedService(database: database, caches: BackendResponseCaches())
        let ids: [TransactionID] = [2, 1, 2, 3, 99]
        let together = await service.transactions(ids: ids)
        #expect(Set(together.keys) == Set(ids))
        for id in ids {
            let batched = try #require(together[id]).get()
            let single = try await service.transaction(id: id)
            #expect(batched == single)
            #expect((batched == nil) == (id == 3 || id == 99))
        }
        #expect(await service.transactions(ids: []).isEmpty)
    }

    // MARK: - Assistant

    /// #77: the capture found from the end is the shortest one the forward scan found.
    @Test func headingsKeepTheirCapture() {
        func scanned(_ line: String) -> String? {
            let scalars = Array(line.unicodeScalars)
            var index = 0
            while index < min(3, scalars.count), TextWhitespace.contains(scalars[index]) { index += 1 }
            let marker = index
            while index < scalars.count, scalars[index] == "#", index - marker < 6 { index += 1 }
            let space = index
            while index < scalars.count, TextWhitespace.contains(scalars[index]) { index += 1 }
            guard space > marker, index > space, index < scalars.count else { return nil }
            for cut in (index + 1)...scalars.count {
                let rest = scalars[cut...].drop(while: TextWhitespace.contains).drop { $0 == "#" }
                if rest.isEmpty { return String(String.UnicodeScalarView(scalars[index..<cut])) }
            }
            return nil
        }
        #expect(AiResearchIngest.heading(of: "## Fees and costs ##") == "Fees and costs")
        #expect(AiResearchIngest.heading(of: "# C# ") == "C# ".trimmingCharacters(in: .whitespaces))
        #expect(AiResearchIngest.heading(of: "# ##") == "#")
        #expect(AiResearchIngest.heading(of: "plain") == nil)
        let alphabet = ["#", " ", "a", "\t"]
        for number in 0..<(1 << 14) {
            var rest = number
            var line = "#"
            for _ in 0..<7 {
                line += alphabet[rest % 4]
                rest /= 4
            }
            #expect(AiResearchIngest.heading(of: line) == scanned(line), "\(line)")
        }
    }

    /// #64: an oversized result still keeps the longest equal previews that fit.
    @Test func oversizedToolResultsKeepTheLongestPreviews() throws {
        let rows = (0..<200).map { WireValue.string("row \($0) “naïve”") }
        let payload = WireValue.object(
            WireObject([
                ("ok", .bool(true)), ("data", .array(rows)),
                ("meta", .object(WireObject([("note", .string(String(repeating: "m", count: 300)))]))),
            ]))
        for limit in [200, 350, 700, 1_500] {
            let text = AiChatPrompts.serializeToolResultForPrompt(payload, maxChars: limit)
            let object = try #require(WireValue.parse(text)?.objectValue)
            #expect(text.count <= limit && object["ok"] == .bool(true))
            let data = try #require(object["data"]?.objectValue)
            let serialized = AiChatPrompts.jsonText(.array(rows))
            #expect(data["originalCharacters"] == .int(serialized.count))
            let preview = try #require(data["preview"]?.stringValue)
            #expect(preview.hasSuffix("…") && serialized.hasPrefix(preview.dropLast()))
            // One more character in each preview would not fit.
            let summaries = [AiChatPrompts.SummarizedValue(payload.objectValue?["meta"] ?? .null), .init(.array(rows))]
            let longer = WireValue.object(
                WireObject([
                    ("ok", .bool(true)), ("meta", summaries[0](preview.count + 1)), ("data", summaries[1](preview.count + 1)),
                ]))
            #expect(AiChatPrompts.jsonText(longer).count > limit)
        }
        // Full values that fit once the other keys are gone are kept whole.
        var extra = WireObject([("ok", .bool(true)), ("data", .int(1))])
        extra["debug"] = .string(String(repeating: "d", count: 100))
        #expect(AiChatPrompts.serializeToolResultForPrompt(.object(extra), maxChars: 40) == #"{"ok":true,"data":1}"#)
    }

    /// #63: a long conversation builds the same prompt from its window as from every row.
    @Test func aTurnReadsTheHistoryItCanSend() async throws {
        let database = try Self.database([])
        try await database.run { session in
            let id = try AiChatRepository.createConversation(session, title: "Test", model: "m").text("id")
            for turn in 0..<7 {
                try AiChatRepository.appendMessage(session, conversationId: id, role: "user", content: "question \(turn)")
                try AiChatRepository.appendMessage(
                    session, conversationId: id, role: "tool", toolName: "tool\(turn)", toolArgs: .object(WireObject()),
                    toolResult: .object(WireObject([("ok", .bool(true)), ("data", .int(turn))])))
                try AiChatRepository.appendMessage(session, conversationId: id, role: "assistant", content: "answer \(turn)")
            }
            let all = try AiChatRepository.getMessages(session, conversationId: id)
            for window in [0, 4, 9, 30] {
                let light = try AiChatRepository.getTurnHistory(session, conversationId: id, window: window)
                #expect(light.map(\.id) == all.map(\.id) && light.map(\.toolName) == all.map(\.toolName))
                #expect(light.last { $0.role == "user" }?.content == all.last { $0.role == "user" }?.content)
                #expect(light.count { $0.toolResult != nil } == all.suffix(window).count { $0.toolResult != nil })
                func prompt(_ history: [AiChatRepository.Message]) -> [AiChatPrompts.Message] {
                    AiChatPrompts.buildChatMessages(
                        toolNames: [], today: "2026-06-15", history: history, userInput: "next", maxHistoryMessages: window, historyStep: 8)
                }
                #expect(prompt(light) == prompt(all))
            }
        }
    }

    /// #68: only the returned rows are shaped, in the same order as before.
    @Test func theLargestTransactionsKeepTheirOrder() async throws {
        let database = try Self.database([
            R4.recipients, R4.account(1),
            R4.transaction(id: 1, date: "2025-03-01", amount: "-20", account: 1),
            R4.transaction(id: 2, date: "2025-03-02", amount: "-75", account: 1),
            R4.transaction(id: 3, date: "2025-03-03", amount: "500", account: 1),
            R4.transaction(id: 4, date: "2025-03-04", amount: "-40", account: 1),
        ])
        func ids(_ topN: Int, _ direction: String) async throws -> [Int64] {
            let answer = try await AiToolsExpenses.largestTransactions.run(
                WireObject([
                    ("from", .string("2025-01-01")), ("to", .string("2025-12-31")), ("topN", .int(topN)),
                    ("direction", .string(direction)),
                ]), AiChatTools.Context(database: database))
            return (answer.objectValue?["data"]?.arrayValue ?? []).map { Int64($0.objectValue?["id"]?.wireNumber ?? 0) }
        }
        #expect(try await ids(2, "expense") == [2, 4])
        #expect(try await ids(10, "both") == [3, 2, 4, 1])
    }
}
