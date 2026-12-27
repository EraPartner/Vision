import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Replays the parity corpus the retired TypeScript parity recorder (frozen, ADR-280) recorded from the TypeScript backend
/// (ADR-270 decision 5): the same migrated database and seed, the same requests in order,
/// through `RoutingAPITransport`, and the JSON compared semantically. `meta.requestId` is left
/// out, and a timestamp the run created (one not written in the seed) is compared by form.
@Suite struct ParityTests {
    struct Step: Decodable {
        let operationId: String
        let method: String
        let path: String
        let hasBody: Bool
        let status: Int
        let response: JSONValue
        /// The multipart upload the step sends instead of a JSON body: the hand-written
        /// upload routes' file parts and text fields, built the way `httpAgent` sends them.
        let multipart: Multipart?
        /// Provider answers from this step on, replacing the corpus's.
        let fetch: [String: Stub]?
        /// Headers the route set itself, such as `Idempotent-Replay`.
        let headers: [String: String]?

        enum CodingKeys: String, CodingKey {
            case operationId, method, path, body, status, response, multipart, fetch, headers
        }

        struct Multipart: Decodable {
            struct FilePart: Decodable {
                let name: String
                let filename: String
                let contentType: String?
                let base64: String
            }

            let fields: [String: String]?
            let files: [FilePart]

            /// The request's `Content-Type` (the boundary the body builds with) and its bytes,
            /// as the recorder's `httpAgent` writes them: each part between `--boundary`
            /// markers, closed by `--boundary--`.
            func encoded() -> (contentType: String, body: Data) {
                let boundary = "VisionParity\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
                var body = Data()
                for (name, value) in fields ?? [:] {
                    body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
                }
                for file in files {
                    // A part without a recorded content type carries no Content-Type header at
                    // all, as the recorder's `attach` without options leaves it to busboy.
                    var head =
                        "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.name)\"; "
                        + "filename=\"\(file.filename)\"\r\n"
                    if let contentType = file.contentType {
                        head += "Content-Type: \(contentType)\r\n"
                    }
                    head += "\r\n"
                    body.append(Data(head.utf8))
                    body.append(Data(base64Encoded: file.base64) ?? Data())
                    body.append(Data("\r\n".utf8))
                }
                body.append(Data("--\(boundary)--\r\n".utf8))
                return ("multipart/form-data; boundary=\(boundary)", body)
            }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            operationId = try container.decode(String.self, forKey: .operationId)
            method = try container.decode(String.self, forKey: .method)
            path = try container.decode(String.self, forKey: .path)
            hasBody = container.contains(.body)
            status = try container.decode(Int.self, forKey: .status)
            response = try container.decode(JSONValue.self, forKey: .response)
            multipart = try container.decodeIfPresent(Multipart.self, forKey: .multipart)
            fetch = try container.decodeIfPresent([String: Stub].self, forKey: .fetch)
            headers = try container.decodeIfPresent([String: String].self, forKey: .headers)
        }
    }

    struct Corpus: Decodable {
        let seed: [String]
        let fetch: [String: Stub]?
        /// The instant the whole corpus recorded under (`setSystemTime`); nil when it
        /// recorded on the wall clock.
        let now: String?
        let steps: [Step]
    }

    /// A recorded provider answer.
    struct Stub: Decodable, Sendable {
        let status: Int
        let body: String
    }

    /// The replay's wall clock. For a corpus recorded on the real clock it advances one
    /// millisecond per step, so every write of one request shares a time and a later step
    /// writes a later one, as the recorder's clock did (lists ordered by `updated_at` keep
    /// their recorded order); a corpus with its own `now` keeps that instant.
    final class StepClock: Sendable {
        private let ms: Mutex<Int64>
        init(_ start: Int64) { ms = Mutex(start) }
        func set(_ value: Int64) { ms.withLock { $0 = value } }
        func instant() -> SQLTimestamps.Instant { SQLTimestamps.Instant(ms: ms.withLock { $0 }) }
    }

    /// The recorder's `fetch`: a recorded answer by URL, anything else unreachable. A step can
    /// replace the answers for the steps from it on. The Ollama client's POST answers come
    /// from the same recorded stubs (the corpus's stubbed Ollama ignores the request body).
    final class StubFetcher: OllamaFetching {
        struct Unreachable: Error, ProviderFailure {
            let url: URL
            var failureMessage: String { "fetch failed: \(url.absoluteString)" }
        }
        private let stubs: Mutex<[String: Stub]>

        init(stubs: [String: Stub]) { self.stubs = Mutex(stubs) }

        func replace(_ next: [String: Stub]) { stubs.withLock { $0 = next } }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            guard let stub = stubs.withLock({ $0[url.absoluteString] }) else { throw Unreachable(url: url) }
            return ProviderResponse(status: stub.status, body: Data(stub.body.utf8))
        }

        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            guard let stub = stubs.withLock({ $0[url.absoluteString] }) else { throw Unreachable(url: url) }
            return ProviderResponse(status: stub.status, body: Data(stub.body.utf8))
        }

        /// The SSRF guard's DNS lookup: the recorded host stood for a public address the day the
        /// corpus recorded (`example.com`), so the replay pins the same fact without a network.
        func resolve(_ host: String) throws -> [String] { ["93.184.216.34"] }
    }

    /// The recorder's `APP_TIMEZONE`; `{{today}}` in a response is that zone's today.
    static let recorderTime = SQLTimestamps(timeZone: TimeZone(identifier: "Europe/Brussels") ?? .current)
    static let todayToken = "{{today}}"

    static let corpusDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("parity")

    /// A database file as `runMigrations` leaves it, plus the area's seed.
    /// `wall` is the clock the seed's triggers read through `now()`: a corpus recorded under
    /// a fixed `now` seeded under that instant (`trg_ai_messages_touch_conversation`, say).
    static func migratedDatabase(
        seed: [String],
        foreignKeysWhileSeeding: Bool = true,
        wall: @escaping @Sendable () -> SQLTimestamps.Instant = SQLConnectionClock.systemNow,
        beforeSeedStatement: (Int) -> Void = { _ in }
    ) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vision-parity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("vision.sqlite3")
        let db = try SQLiteConnection(path: file.path)
        try db.registerVisionFunctions(clock: SQLConnectionClock(wall: wall))
        try db.registerSchemaFunctions()
        try db.execute("PRAGMA foreign_keys = OFF")
        try db.execute("BEGIN IMMEDIATE")
        try db.execute(
            "CREATE TABLE vision_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, sha256 TEXT NOT NULL, applied_at TEXT NOT NULL)"
        )
        for entry in MigrationLedger.expected {
            let sql = try String(
                contentsOf: PersistenceTests.migrations.appendingPathComponent("\(entry.name).sql"), encoding: .utf8)
            try db.execute(sql)
            _ = try db.query(
                "INSERT INTO vision_migrations VALUES (?, ?, ?, '2026-11-07T00:00:00.000Z')",
                [.integer(entry.version), .text(entry.name), .text(entry.sha256)])
        }
        try db.execute("PRAGMA user_version = \(MigrationLedger.expected.count)")
        try db.execute("COMMIT")
        // The P27 recorders seed with the foreign keys off, as their partial fixtures need.
        if foreignKeysWhileSeeding { try db.execute("PRAGMA foreign_keys = ON") }
        for (index, statement) in seed.enumerated() {
            beforeSeedStatement(index)
            try db.execute(statement)
        }
        return file
    }

    /// The `YYYY-MM-DDTHH:mm:ss.sssZ` form of every canonical timestamp the seed writes.
    static func seedTimestamps(_ seed: [String]) -> Set<String> {
        var found: Set<String> = []
        for statement in seed {
            let bytes = Array(statement.utf8)
            guard bytes.count >= 27 else { continue }
            for start in 0...(bytes.count - 27) {
                let candidate = String(decoding: bytes[start..<(start + 27)], as: UTF8.self)
                if let iso = SQLRow.isoMilliseconds(fromCanonical: candidate) { found.insert(iso) }
            }
        }
        return found
    }

    /// `toISOString()` text, or the stored microsecond text a `json_object` embeds.
    static func isTimestampForm(_ text: String) -> Bool {
        guard text.hasSuffix("Z"), Instant(text) != nil else { return false }
        if text.count == 24 {
            return SQLRow.isoMilliseconds(fromCanonical: String(text.dropLast()) + "000Z") != nil
        }
        return text.count == 27 && SQLRow.isoMilliseconds(fromCanonical: text) != nil
    }

    static let uuidToken = "{{uuid}}"

    static func isUuidForm(_ text: String) -> Bool {
        text.count == 36 && text.components(separatedBy: "-").map { $0.count } == [8, 4, 4, 4, 12]
    }

    /// A `{{uuid}}` the run recorded: the answer holds a random UUID (as a written
    /// timestamp holds a written time), so the comparison checks the form only.
    static func uuidDifference(_ expected: String, _ actual: String, at path: String) -> String? {
        var wanted = Substring(expected)
        var got = Substring(actual)
        while let range = wanted.range(of: uuidToken) {
            let prefix = wanted[wanted.startIndex..<range.lowerBound]
            guard got.hasPrefix(prefix) else { return "\(path): \(actual) is not \(expected)" }
            got = got.dropFirst(prefix.count)
            guard got.count >= 36, isUuidForm(String(got.prefix(36))) else {
                return "\(path): \(actual) has no UUID where \(expected) has one"
            }
            got = got.dropFirst(36)
            wanted = wanted[range.upperBound...]
        }
        return got == wanted ? nil : "\(path): \(actual) is not \(expected)"
    }

    /// The first difference between `expected` and `actual`, or nil when they match.
    /// `relativeTolerance` (0, exact, unless a corpus opts in) bounds the gap between two
    /// non-integral numbers relative to their magnitude.
    static func difference(
        _ expected: JSONValue, _ actual: JSONValue, at path: String, seedTimes: Set<String>, today: String = "",
        relativeTolerance: Double = 0
    ) -> String? {
        switch (expected, actual) {
        case (.double(let want), .double(let got)) where relativeTolerance > 0:
            return abs(want - got) <= relativeTolerance * Swift.max(1, abs(want), abs(got))
                ? nil : "\(path): \(expected) != \(actual)"
        case (.object(let want), .object(let got)):
            if Set(want.keys) != Set(got.keys) {
                return "\(path): keys \(want.keys.sorted()) != \(got.keys.sorted())"
            }
            for key in want.keys.sorted() {
                if let found = difference(
                    want[key]!, got[key]!, at: "\(path).\(key)", seedTimes: seedTimes, today: today,
                    relativeTolerance: relativeTolerance)
                {
                    return found
                }
            }
            return nil
        case (.array(let want), .array(let got)):
            if want.count != got.count { return "\(path): \(want.count) items != \(got.count)" }
            for (index, pair) in zip(want, got).enumerated() {
                if let found = difference(
                    pair.0, pair.1, at: "\(path)[\(index)]", seedTimes: seedTimes, today: today,
                    relativeTolerance: relativeTolerance)
                {
                    return found
                }
            }
            return nil
        case (.string(let want), .string(let got)) where want == todayToken:
            return got == today ? nil : "\(path): \(got) is not today (\(today))"
        case (.string(let want), .string(let got)) where want.contains(uuidToken):
            return uuidDifference(want, got, at: path)
        case (.string(let want), .string(let got)) where isTimestampForm(want) && !seedTimes.contains(want):
            // A timestamp the run wrote must not be one the seed wrote: a write that skipped
            // `updated_at = now()` would keep the seed's.
            if !isTimestampForm(got) { return "\(path): \(got) is not a timestamp" }
            return seedTimes.contains(got) ? "\(path): \(got) is the seed's timestamp, not a new one" : nil
        case (.int(let want), .double(let got)), (.double(let got), .int(let want)):
            return Double(want) == got ? nil : "\(path): \(want) != \(got)"
        default:
            return expected == actual ? nil : "\(path): \(expected) != \(actual)"
        }
    }

    /// The body without `meta.requestId`, and without `meta` when nothing else is in it.
    static func withoutRequestId(_ body: JSONValue) -> JSONValue {
        guard case .object(var fields) = body, case .object(var meta)? = fields["meta"] else { return body }
        meta["requestId"] = nil
        fields["meta"] = meta.isEmpty ? nil : .object(meta)
        return .object(fields)
    }

    /// How a typed answer's value differs from its JSON form decoded (ADR-292), or nil. A value
    /// the screen type refuses must be refused by the decoder too.
    static func typedDifference(_ answer: any InProcessAnswer) throws -> String? {
        let data = try answer.wireData()
        let value = answer.screenValue
        func compare<Value: Decodable & Equatable>(_ value: Value) -> String? {
            do {
                let decoded = try data.decode(Value.self)
                return decoded == value ? nil : "typed \(value) is not \(decoded)"
            } catch { return "typed \(value), but its JSON form does not decode: \(error)" }
        }
        guard let comparable = value as? any (Decodable & Equatable) else { return "\(type(of: value)) cannot be compared" }
        return compare(comparable)
    }

    static func replay(_ area: String, relativeTolerance: Double = 0) async throws {
        let data = try Data(contentsOf: corpusDirectory.appendingPathComponent("\(area).json"))
        // The AI corpora were recorded with `OLLAMA_URL` at `AiSettings`' default. It is not set
        // here: `setenv` can move the environment while a parallel test reads it.
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        // The instant the corpus recorded under: a today-dependent area replays on the
        // same wall clock, an ordinary one on the real one.
        let now: Int64
        if let recorded = corpus.now, let instant = Instant(recorded) {
            now = Int64((instant.date.timeIntervalSince1970 * 1000).rounded(.down))
        } else {
            now = Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        }
        let clock = StepClock(now)
        // A corpus with its own `now` recorded on that frozen clock; one recorded on the real
        // clock wrote a later time at every step.
        let advancesPerStep = corpus.now == nil
        let wall: @Sendable () -> SQLTimestamps.Instant = { clock.instant() }
        // The recorder seeded under `setSystemTime` too, so a frozen corpus's seed triggers
        // read the same `now()`. A real-clock corpus gives every seed statement its own
        // millisecond before the first step: two in one millisecond would tie in a list ordered
        // by a trigger's `updated_at`.
        let file = try migratedDatabase(seed: corpus.seed, wall: wall) { index in
            if advancesPerStep { clock.set(now - Int64(corpus.seed.count - index)) }
        }
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(
            path: file.path, time: recorderTime, wall: wall,
            attachmentsDirectory: file.deletingLastPathComponent().appendingPathComponent("attachments").path)
        let fetcher = StubFetcher(stubs: corpus.fetch ?? [:])
        let services = InProcessBackend.AppDependencies(database: database, fetcher: fetcher)
        let backend = InProcessBackend.live(services)
        let transport = RoutingAPITransport(backend: backend)
        let seedTimes = seedTimestamps(corpus.seed)
        // The bodies go out as `JSON.stringify` wrote them: key order decides issue order.
        guard case .array(let rawSteps)? = WireValue.parse(data)?.objectValue?["steps"] else {
            Issue.record("\(area): the corpus has no steps")
            return
        }
        for (index, step) in corpus.steps.enumerated() {
            let label = "\(area) step \(index): \(step.method) \(step.path)"
            if advancesPerStep { clock.set(now + Int64(index)) }
            if let next = step.fetch { fetcher.replace(next) }
            let url = try #require(URL(string: "http://127.0.0.1:3001" + Self.fetchEncoded(step.path)))
            let method = try #require(HTTPMethod(rawValue: step.method), "\(label)")
            var headers = step.hasBody ? ["Content-Type": "application/json"] : [:]
            var body: Data? = nil
            if let multipart = step.multipart {
                let encoded = multipart.encoded()
                headers["Content-Type"] = encoded.contentType
                body = encoded.body
            } else if step.hasBody {
                body = rawSteps[index].objectValue?["body"].map { Data($0.jsonText.utf8) }
            }
            var request = APIRequest(method: method, url: url, headers: headers, body: body)
            // Express routes non-strictly: an empty trailing `{id}` (`/items/`) is the parent
            // path `/items`, so a fuzzed empty id can land on the list route. The replay serves
            // the parent route Express ran.
            var expectedOperationId = step.operationId
            var parentLeftToFallback = false
            if backend.match(request) == nil, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                parts.percentEncodedPath.count > 1, parts.percentEncodedPath.hasSuffix("/")
            {
                parts.percentEncodedPath.removeLast()
                if let parentURL = parts.url {
                    let parent = APIRequest(method: method, url: parentURL, headers: headers, body: body)
                    if let parentMatch = backend.match(parent) {
                        request = parent
                        expectedOperationId = parentMatch.0.operationId
                    } else {
                        // Neither the path nor its parent is served: the request fails as
                        // backend-unavailable in the app.
                        parentLeftToFallback = true
                    }
                }
            }
            guard let matched = backend.match(request) else {
                if parentLeftToFallback, step.status != 404 { continue }
                // Express's own "Not Found" for a path no route template serves (an empty id):
                // no handler answers it on either side, and no operation serves it in the app.
                let recorded = rawSteps[index].objectValue?["response"]?.objectValue?["error"]?.objectValue
                let expressNotFound = step.status == 404
                    && (recorded?["message"]?.stringValue ?? "").hasPrefix("Not Found: ")
                #expect(expressNotFound, "\(label) is not ported")
                continue
            }
            #expect(matched.0.operationId == expectedOperationId, "\(label)")
            let response = try await transport.send(request)
            // The recorder read an investigation only once its background run had finished.
            await services.investigations.finishRuns()
            if response.status >= 500, step.status < 500 {
                print("parity server-error body at \(label): \(String(decoding: response.body, as: UTF8.self))")
            } else if response.status != step.status, response.status >= 400 {
                print("parity unexpected error body at \(label): \(String(decoding: response.body, as: UTF8.self))")
            }
            #expect(
                response.status == step.status,
                "\(label): \(response.status == step.status ? "" : String(decoding: response.body, as: UTF8.self))")
            if let answer = response.answer {
                let differs = try Self.typedDifference(answer)
                #expect(differs == nil, "\(label): \(differs ?? "")")
            }
            // Headers the route set itself, such as execute's `Idempotent-Replay`.
            for (wanted, value) in step.headers ?? [:] {
                let got = response.headers.first { $0.key.lowercased() == wanted.lowercased() }?.value
                #expect(got == value, "\(label): header \(wanted)")
            }
            // A 204 has no body; the recorder writes it as `{}`.
            let today = SQLTimestamps.formatDate(recorderTime.localDate(of: .init(ms: now)))
            // A streamed file answer (the exports' text/csv and x-ndjson) never parses as
            // the envelope: the corpus holds its raw text, compared byte-for-byte with the
            // today token applied.
            // A binary answer (an attachment download) is recorded as the base64 of its
            // bytes; the response body is compared with them exactly.
            if case .object(let expected) = step.response, expected.count == 1,
                case .string(let base64)? = expected["buffer"]
            {
                #expect(response.body == Data(base64Encoded: base64), "\(label)")
                continue
            }
            if case .string(let expected) = step.response {
                let actual = String(decoding: response.body, as: UTF8.self)
                let wanted = expected.replacingOccurrences(of: todayToken, with: today)
                let found = wanted.contains(uuidToken)
                    ? Self.uuidDifference(wanted, actual, at: "response")
                    : (actual == wanted ? nil : "response: \(actual) is not \(wanted)")
                #expect(found == nil, "\(label): \(found ?? "")")
                continue
            }
            let parsedBody = response.body.isEmpty ? JSONValue.object([:]) : try JSONDecoder().decode(JSONValue.self, from: response.body)
            if step.operationId == NativeReportPDFOperation.operationId, step.status == 200 {
                let found = try Self.reportDifference(step.response, parsedBody)
                #expect(found == nil, "\(label): \(found ?? "")")
                continue
            }
            let found = difference(
                step.response, withoutRequestId(parsedBody), at: "response", seedTimes: seedTimes, today: today,
                relativeTolerance: relativeTolerance)
            #expect(found == nil, "\(label): \(found ?? "")")
            if case .object(let fields) = parsedBody, case .object(let meta)? = fields["meta"] {
                #expect(meta["requestId"] != nil, "\(label)")
                #expect(response.headers["x-request-id"] != nil, "\(label)")
            }
        }
    }

    /// The recorded answer is the HTML the reports were printed from; the report has to say the same.
    private static func reportDifference(_ recorded: JSONValue, _ answer: JSONValue) throws -> String? {
        let recorded = WireValue(recorded)["data"]
        let document = try answer["data"]?.decode(NativeReportDocument.self)
        guard let document else { return "no document" }
        let html = recorded["html"].s
        let words = ReportWords.recorded(html.components(separatedBy: "<body>").last ?? "")
        let told = ReportWords.told(document.cover) + ReportWords.told(document.chapters)
        if recorded["filename"].s != document.filename { return "filename \(document.filename)" }
        if words != told {
            let common = words.commonPrefix(with: told).count
            return "want …\(words.dropFirst(max(0, common - 40)).prefix(160))\n  got  …\(told.dropFirst(max(0, common - 40)).prefix(160))"
        }
        return ReportWords.difference(ReportWords.recordedShapes(html), ReportWords.toldShapes(document.chapters))
    }

    /// The path as `fetch` sends it: characters a URL cannot hold are percent-encoded and
    /// existing `%XX` escapes are kept. `URL(string:)` alone re-encodes every `%` once a path
    /// holds an invalid character such as a raw space.
    static func fetchEncoded(_ path: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed.union(.urlPathAllowed)
        allowed.insert(charactersIn: "%?&=#")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    @Test func tags() async throws {
        try await Self.replay("tags")
    }

    @Test func settings() async throws {
        try await Self.replay("settings")
    }

    @Test func accounts() async throws {
        try await Self.replay("accounts")
    }

    @Test func splits() async throws {
        try await Self.replay("splits")
    }

    @Test func categories() async throws {
        try await Self.replay("categories")
    }

    @Test func recipients() async throws {
        try await Self.replay("recipients")
    }

    @Test func transactions() async throws {
        try await Self.replay("transactions")
    }

    @Test func planned() async throws {
        try await Self.replay("planned")
    }

    @Test func attachments() async throws {
        try await Self.replay("attachments")
    }

    @Test func exchangeRates() async throws {
        try await Self.replay("exchange-rates")
        try await Self.replay("exchange-rates-empty")
    }

    @Test func importParsers() async throws {
        try await Self.replay("importParsers")
    }

    @Test func importBatches() async throws {
        try await Self.replay("importBatches")
    }

    @Test func importReview() async throws {
        try await Self.replay("importReview")
    }

    @Test func importCommit() async throws {
        try await Self.replay("importCommit")
    }

    @Test func info() async throws {
        try await Self.replay("info")
    }

    @Test func importUploads() async throws {
        try await Self.replay("importUploads")
    }

    @Test func investments() async throws {
        try await Self.replay("investments")
    }

    @Test func investmentWrites() async throws {
        try await Self.replay("investmentWrites")
    }

    @Test func portfolioImportProbe() async throws {
        try await Self.replay("portfolioImportProbe")
    }

    @Test func reports() async throws {
        try await Self.replay("reports")
    }

    @Test func bankBalances() async throws {
        try await Self.replay("bank-balances")
    }

    @Test func savedCharts() async throws {
        try await Self.replay("savedCharts")
    }

    @Test func watchlist() async throws {
        try await Self.replay("watchlist")
    }

    @Test func market() async throws {
        try await Self.replay("market")
    }

    @Test func providerKeys() async throws {
        try await Self.replay("providerKeys")
    }

    @Test func researchDossiers() async throws {
        try await Self.replay("researchDossiers")
    }

    @Test func research() async throws {
        try await Self.replay("research")
    }

    @Test func researchMacro() async throws {
        try await Self.replay("researchMacro")
    }

    @Test func researchForecast() async throws {
        try await Self.replay("researchForecast")
    }

    @Test func researchMappings() async throws {
        try await Self.replay("researchMappings")
    }

    @Test func crossWorkspace() async throws {
        try await Self.replay("crossWorkspace")
    }

    @Test func deductionCandidates() async throws {
        try await Self.replay("deductions")
    }

    @Test func insightsDigest() async throws {
        try await Self.replay("insights")
    }

    @Test func belgianTax() async throws {
        try await Self.replay("belgianTax")
    }

    @Test func aggregations() async throws {
        try await Self.replay("aggregations")
    }

    @Test func forecast() async throws {
        // prophet_lite and the backtests solve a linear system over sin/cos features, which
        // magnifies a last-bit difference between JavaScriptCore's and the platform's libm
        // (the same reason ForecastParityTests tolerates them); 1e-9 relative is far below a cent.
        try await Self.replay("forecast", relativeTolerance: 1e-9)
    }

    @Test func analysisCatalog() async throws {
        try await Self.replay("analysisCatalog")
    }

    @Test func analysisSaved() async throws {
        try await Self.replay("analysisSaved")
    }

    @Test func analysisSavedWrites() async throws {
        try await Self.replay("analysisSavedWrites")
    }

    @Test func analysisProposals() async throws {
        try await Self.replay("analysisProposals")
    }

    @Test func analysisProposalGenerate() async throws {
        try await Self.replay("analysisProposalGenerate")
    }

    @Test func analysisMonitors() async throws {
        try await Self.replay("analysisMonitors")
    }

    @Test func analysisExtensions() async throws {
        try await Self.replay("analysisExtensions")
    }

    @Test func analysisExecution() async throws {
        try await Self.replay("analysisExecution")
    }

    /// The seeded mutations of each area's requests and provider answers (recorded by the retired TypeScript recorder, frozen by ADR-280).
    @Test(arguments: [
        "tags-mutations", "settings-mutations", "exchange-rates-mutations", "accounts-mutations", "categories-mutations",
        "recipients-mutations", "transactions-mutations", "planned-mutations", "importParsers-mutations",
        "importBatches-mutations",
        "importReview-mutations", "importUploads-mutations", "investments-mutations",
        "investmentWrites-mutations", "portfolio-transactions-mutations", "prices-mutations", "exposure-mutations",
        "portfolio-parsers-mutations", "portfolio-batches-mutations",
        "portfolio-overrides-mutations", "portfolio-reconciliation-mutations",
        "portfolio-commit-mutations", "portfolio-uploads-mutations",
        "portfolio-rollback-mutations", "portfolio-repairs-mutations", "portfolio-figures-mutations",
        "account-totals-mutations", "bank-balances-mutations", "savedCharts-mutations",
        "aiConversations-mutations", "aiModels-mutations", "aiChat-mutations",
        "analysisProposalGenerate-mutations",
        "aiResearchDocuments-mutations", "aiResearch-mutations", "adminDatabase-mutations",
        "adminProviders-mutations",
        "aggregations-mutations", "splits-mutations", "crossWorkspace-mutations", "deductions-mutations",
        "importCommit-mutations", "watchlist-mutations",
    ])
    func mutations(_ area: String) async throws {
        try await Self.replay(area)
    }

    @Test func aiConversations() async throws {
        try await Self.replay("aiConversations")
    }

    @Test func aiModels() async throws {
        try await Self.replay("aiModels")
    }

    @Test func aiChat() async throws {
        try await Self.replay("aiChat")
    }

    @Test func aiResearchDocuments() async throws {
        try await Self.replay("aiResearchDocuments")
    }

    @Test func aiResearch() async throws {
        try await Self.replay("aiResearch")
    }

    @Test func adminDatabase() async throws {
        try await Self.replay("adminDatabase")
    }

    @Test func adminProviders() async throws {
        try await Self.replay("adminProviders")
    }

    /// Every recorded corpus in `parity/` is replayed by a test above, so a recording added
    /// without its replay (as `importBatches-mutations` once was) fails here.
    @Test func everyCorpusIsReplayed() throws {
        let replayed: Set<String> = [
            "tags", "settings", "accounts", "recipients", "planned", "splits", "attachments", "categories",
            "transactions", "exchange-rates", "exchange-rates-empty", "importParsers", "importBatches",
            "importReview", "importCommit", "info", "importUploads", "investments", "investmentWrites",
            "portfolioImportProbe", "reports", "bank-balances",
            "tags-mutations", "settings-mutations", "exchange-rates-mutations", "accounts-mutations",
            "categories-mutations", "recipients-mutations", "transactions-mutations", "planned-mutations",
            "importParsers-mutations", "importBatches-mutations", "importReview-mutations",
            "importUploads-mutations", "investments-mutations", "investmentWrites-mutations",
            "portfolio-transactions-mutations", "aggregations", "forecast",
            "prices-mutations", "exposure-mutations", "portfolio-parsers-mutations",
            "portfolio-batches-mutations", "portfolio-overrides-mutations",
            "portfolio-reconciliation-mutations", "portfolio-commit-mutations",
            "portfolio-uploads-mutations", "portfolio-rollback-mutations",
            "portfolio-repairs-mutations", "portfolio-figures-mutations", "account-totals-mutations",
            "bank-balances-mutations", "savedCharts", "savedCharts-mutations", "crossWorkspace",
            "deductions", "insights", "belgianTax", "analysisCatalog", "analysisSaved",
            "analysisSavedWrites", "analysisProposals", "analysisMonitors", "analysisExtensions",
            "analysisExecution", "watchlist", "market", "providerKeys", "researchDossiers",
            "research", "researchMacro", "researchForecast", "researchMappings",
            "aiConversations", "aiModels", "aiChat", "aiResearchDocuments", "aiResearch",
            "aiConversations-mutations", "aiModels-mutations", "aiChat-mutations",
            "analysisProposalGenerate", "analysisProposalGenerate-mutations",
            "aiResearchDocuments-mutations", "aiResearch-mutations",
            "adminDatabase", "adminDatabase-mutations", "adminProviders",
            "adminProviders-mutations",
            "aggregations-mutations", "splits-mutations", "crossWorkspace-mutations", "deductions-mutations",
            "importCommit-mutations", "watchlist-mutations",
        ]
        let recorded = Set(
            try FileManager.default.contentsOfDirectory(atPath: Self.corpusDirectory.path)
                .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        #expect(recorded.subtracting(replayed).isEmpty, "not replayed: \(recorded.subtracting(replayed).sorted())")
    }

    /// A stale list without `db_only` starts `warmCache` in the background, which the corpus
    /// cannot record in order: the rates appear once the refresh has run.
    @Test func staleListRefreshesInTheBackground() async throws {
        let file = try Self.migratedDatabase(seed: [])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let corpus = try JSONDecoder().decode(
            Corpus.self, from: Data(contentsOf: Self.corpusDirectory.appendingPathComponent("exchange-rates.json")))
        let database = BackendDatabase(path: file.path, time: Self.recorderTime)
        let backend = InProcessBackend.live(.init(database: database, fetcher: StubFetcher(stubs: corpus.fetch ?? [:])))
        let transport = RoutingAPITransport(backend: backend)
        let url = try #require(URL(string: "http://127.0.0.1:3001/api/info/exchange-rates"))
        let response = try await transport.send(APIRequest(method: .get, url: url, headers: [:], body: nil))
        #expect(response.status == 200)
        var stored = 0
        for _ in 0..<200 {
            stored = try await database.run { session in
                try session.rows("SELECT currency_code FROM exchange_rates WHERE is_latest = 1").count
            }
            if stored > 0 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        // The recorded ECB and open.er-api answers hold seven usable quotes besides EUR.
        #expect(stored == 7)
    }

    @Test func everyPortedOperationHasACorpus() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.corpusDirectory.path)
            .filter { $0.hasSuffix(".json") }
        var covered: Set<String> = []
        for file in files {
            let data = try Data(contentsOf: Self.corpusDirectory.appendingPathComponent(file))
            covered.formUnion(try JSONDecoder().decode(Corpus.self, from: data).steps.map(\.operationId))
        }
        // GET /api/ai/model/fit reports the machine's total memory, and
        // GET /api/admin/database/stats reports the host's own database file bytes and
        // dbstat page accounting; neither can be pinned across hosts, so their Swift ports
        // are covered by AiModelTests and AdminDatabaseTests instead. The two admin
        // observability routes report the HTTP plane they run in — the route manifest is
        // the Express app the TypeScript backend scans (the recorder mounts one area's
        // router only), and the request metrics carry the middleware's wall-clock
        // latencies — so their Swift ports are covered by AdminMonitoringTests instead.
        // Taking back a payment's link never existed in TypeScript: BugSweepOpenQuestionsTests.
        let corpusExemptIds: Set<String> = [
            "getAiModelFit", "adminDatabaseStats", "adminMetricsRequests", "adminListEndpoints",
            "unlinkPlannedExecution",
        ]
        #expect(PortedOperations.ids.subtracting(corpusExemptIds).isSubset(of: covered))
    }
}

/// The helpers whose JavaScript semantics the corpus only samples, against values Bun gave.
@Suite struct BackendInputTests {
    @Test func slugifyMatchesTheSharedUtility() {
        let cases: [(String, String)] = [
            ("  Groceries   Weekly!! ", "groceries-weekly"), ("Café İstanbul", "caf-istanbul"), ("a - b", "a-b"),
            ("--x--", "x"), ("a\u{00A0}\u{2028}b", "a-b"), ("-!-a-!-", "a"), ("KELVIN \u{212A}", "kelvin-k"),
            ("x\u{0085}y", "xy"), ("ÀÉÎ", ""), ("a_b.c", "abc"), ("\tTab\nNew\r", "tab-new"), ("", ""), ("  ", ""),
            ("a—b", "ab"), ("ŞİŞLİ 2020", "ili-2020"), ("--", ""), ("a!-!b", "a-b"),
        ]
        for (input, slug) in cases { #expect(slugify(input) == slug, "\(input)") }
    }

    @Test func parseIntMatchesJavaScript() {
        let cases: [(String, Double?)] = [
            ("12", 12), (" +7x", 7), ("-0", 0), ("1e3", 1), ("0x10", 0), ("abc", nil), ("", nil), ("\u{00A0} 42", 42),
            ("99999999999999999999", 1e20), ("9007199254740993", 9_007_199_254_740_992), ("-5", -5),
        ]
        for (input, value) in cases { #expect(IntegralDouble.parse(input) == value, "\(input)") }
    }

    /// The wire-query codec reads queries as the recorded corpus does.
    @Test func wireQueryParsingMatchesTheCorpus() {
        let cases: [(String, [String])] = [
            ("=x", ["=x"]), ("&&a", ["a="]), ("a", ["a="]), ("a=%E0%A4&b=%zz", ["a=\u{FFFD}", "b=%zz"]),
            ("a=+1+", ["a= 1 "]), ("a=1=2", ["a=1=2"]), ("=", ["="]), ("a=%", ["a=%"]), ("a=%4", ["a=%4"]),
            ("a=%e2%82%ac", ["a=€"]), ("%61=1", ["a=1"]),
        ]
        for (query, pairs) in cases {
            #expect(WireQueryCodec.parse(query).map { "\($0.name)=\($0.value ?? "")" } == pairs, "\(query)")
        }
    }

    @Test func parseFloatMatchesJavaScript() {
        let cases: [(String, String)] = [
            ("1.2.3", "1.2"), (".", "NaN"), (".5", "0.5"), ("5.", "5"), ("007", "7"), ("..5", "NaN"), ("162.2.5", "162.2"),
        ]
        for (input, text) in cases {
            #expect(SQLArguments.wireText(ExchangeRatesArea.parseFloat(input)) == text, "\(input)")
        }
    }

    @Test func numberCoercionMatchesJavaScript() {
        let cases: [(String, String)] = [
            (" 0x1F ", "31"), ("1e", "NaN"), (".5", "0.5"), ("5.", "5"), ("+.e1", "NaN"), ("-Infinity", "-Infinity"),
            ("infinity", "NaN"), ("1_000", "NaN"), ("\u{00A0}12\n", "12"), ("0b101", "5"), ("-0b1", "NaN"),
            ("00012", "12"), ("1e1000", "Infinity"), ("0x", "NaN"), ("1e+2", "100"), ("-.5e-1", "-0.05"), ("+5", "5"),
            (" ", "0"),
        ]
        for (input, text) in cases {
            #expect(SQLArguments.wireText(NumberText.fromString(input)) == text, "\(input)")
        }
    }

    @Test func jsonTextMatchesJavaScript() throws {
        let parsed = try #require(
            WireValue.parse(
                #"{"b":1,"2":2,"a":{"1":0,"x":[1e21,-0,0.1,1e-7,123456789012345680000]},"10":3,"4294967295":4,"4294967294":5}"#
            ))
        #expect(
            parsed.jsonText
                == #"{"2":2,"10":3,"4294967294":5,"b":1,"a":{"1":0,"x":[1e+21,0,0.1,1e-7,123456789012345680000]},"4294967295":4}"#
        )
        #expect(WireValue.parse(#"{"a":1,"b":2,"a":3}"#)?.jsonText == #"{"a":3,"b":2}"#)
        #expect(WireValue.string("\u{01}\u{2028}\"\\\u{08}\u{7F}/").jsonText == "\"\\u0001\u{2028}\\\"\\\\\\b\u{7F}/\"")
        for text in [#"[1,]"#, #"{"a":1,}"#, "01", "1.", "-", #""\x""#, "[1] x", "tru", "\"\t\""] {
            #expect(WireValue.parse(text) == nil, "\(text)")
        }
        #expect(WireValue.parse("1E5") == .number(100_000))
    }
}
