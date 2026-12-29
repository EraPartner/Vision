public import Foundation
import Observation

public enum ResearchReadKey: Sendable {
    private static func key(_ values: [String]) -> String {
        String(decoding: (try? APIBody.encode(values)) ?? Data(), as: UTF8.self)
    }
    public static func search(source: ResearchSearchSource, query: String) -> String {
        key(["search", source.rawValue, query])
    }
    public static func chart(symbol: String, range: String, assetClass: String? = nil, provider: String? = nil)
        -> String
    { key(["research-chart", symbol, range, assetClass ?? "", provider ?? ""]) }
    public static func scorecard(symbol: String, assetClass: String? = nil) -> String {
        key(["research-scorecard", symbol, assetClass ?? ""])
    }
    public static func quotes(symbols: [String], detail: String = "basic") -> String {
        key(["market-quotes", detail] + symbols)
    }
    public static func marketChart(symbol: String, range: String, interval: String) -> String {
        key(["market-chart", symbol, range, interval])
    }
    public static func news(symbols: [String], count: Int) -> String { key(["market-news", String(count)] + symbols) }
    public static let watchlist = "watchlist"
    public static let investments = "research-investments-all-500"
}
@MainActor public final class ResearchReadCache: Sendable {
    private struct Entry {
        let value: any Sendable
        let date: Date
        var used: Int
    }
    private struct Pending {
        let id: UUID
        let task: Task<(any Sendable, Date), any Error>
        /// False once the reader left the screen that asked; asking again makes it true.
        var isWanted = true
    }
    /// The most answers kept at once. Search results, quotes and chart series are keyed by what
    /// was asked, so without a bound every query typed would stay in memory for the session.
    public static let defaultCapacity = 24
    /// How long a screen reuses fundamentals, analysts and news. The backend keeps a good answer for
    /// hours and a partial one for a minute, so a screen that holds one longer hides the full one.
    nonisolated static let providerFreshFor: TimeInterval = 60

    private var entries: [String: Entry] = [:]
    private var pending: [String: Pending] = [:]
    private var abandoning: Task<Void, Never>?
    private var useCounter = 0
    private let capacity: Int
    private let now: @Sendable () -> Date
    public init(capacity: Int = ResearchReadCache.defaultCapacity, now: @escaping @Sendable () -> Date = { Date() }) {
        self.capacity = max(1, capacity)
        self.now = now
    }

    /// How many answers are kept, for tests.
    public var count: Int { entries.count }

    private func touch(_ key: String) {
        guard var entry = entries[key] else { return }
        useCounter += 1
        entry.used = useCounter
        entries[key] = entry
    }

    /// Drops the least recently used answers until `capacity` remain.
    private func evictOverflow(keeping key: String) {
        while entries.count > capacity {
            let oldest = entries.filter { $0.key != key }.min { $0.value.used < $1.value.used }
            guard let oldest else { return }
            entries[oldest.key] = nil
        }
    }
    public func request<Value: Sendable>(
        key: String, freshFor: TimeInterval, force: Bool = false, fetch: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await datedRequest(key: key, freshFor: freshFor, force: force, fetch: fetch).value
    }

    /// The timestamp belongs to the response, even across coalesced requests and cache hits.
    func datedRequest<Value: Sendable>(
        key: String, freshFor: TimeInterval, force: Bool = false, fetch: @escaping @Sendable () async throws -> Value
    ) async throws -> (value: Value, received: Date) {
        if !force, let entry = entries[key], now().timeIntervalSince(entry.date) < freshFor,
            let value = entry.value as? Value
        {
            touch(key)
            return (value, entry.date)
        }
        let current: Pending
        if let existing = pending[key] {
            pending[key]?.isWanted = true
            current = existing
        } else {
            current = Pending(id: UUID(), task: Task { [now] in (try await fetch() as any Sendable, now()) })
            pending[key] = current
        }
        do {
            let (raw, received) = try await current.task.value
            guard let value = raw as? Value else { throw ResearchDecode.failure("Research cache type mismatch") }
            if pending[key]?.id == current.id {
                useCounter += 1
                entries[key] = Entry(value: value, date: received, used: useCounter)
                evictOverflow(keeping: key)
                pending[key] = nil
            }
            return (value, received)
        } catch {
            if pending[key]?.id == current.id { pending[key] = nil }
            throw error
        }
    }
    /// The reader left the screen: every read in flight that nobody asks for again within `grace`
    /// is cancelled. The next screen, or a quick return, often wants the same answer and joins the
    /// read that is under way.
    func abandonReads(after grace: Duration = .seconds(1)) {
        for key in pending.keys { pending[key]?.isWanted = false }
        abandoning?.cancel()
        guard !pending.isEmpty else { return }
        abandoning = Task { [weak self] in
            do { try await Task.sleep(for: grace) } catch { return }
            self?.cancelUnwantedReads()
        }
    }
    private func cancelUnwantedReads() {
        for (key, read) in pending where !read.isWanted {
            // Out of `pending` first, so that nobody joins a cancelled read.
            pending[key] = nil
            read.task.cancel()
        }
    }
    public func cached<Value: Sendable>(key: String, as type: Value.Type) -> Value? {
        entries[key]?.value as? Value
    }
    public func invalidate(prefix: String? = nil) {
        guard let prefix else {
            entries.removeAll()
            pending.removeAll()
            return
        }
        entries = entries.filter { !$0.key.hasPrefix(prefix) }
        pending = pending.filter { !$0.key.hasPrefix(prefix) }
    }
    public func invalidate(key: String) {
        entries[key] = nil
        pending[key] = nil
    }
}
public enum ResearchSearchSource: String, Sendable { case research, market }
/// Whether a position is in the quoted instrument: it is priced from that Yahoo symbol, has it as
/// its own ticker, or is the coin of a `BTC-USD` pair.
enum ResearchHeldSymbol: Int, Sendable {
    case priceSource, ticker, coin

    static func match(_ quoted: String, symbol: String?, provider: OpenAPI.PriceProvider?, source: String?)
        -> Self?
    {
        let quoted = quoted.uppercased()
        let ticker = symbol?.uppercased()
        let source = provider == .yahoo ? source?.uppercased() : nil
        if source == quoted { return .priceSource }
        if ticker == quoted { return .ticker }
        guard quoted.hasSuffix("-USD") else { return nil }
        let coin = String(quoted.dropLast(4))
        return ticker == coin || source == coin ? .coin : nil
    }
}

@MainActor @Observable public final class ResearchSearchModel: Sendable {
    public var searchText = "" { didSet { if searchText != oldValue { queueSearch() } } }
    public var isOnline = true {
        didSet { if isOnline != oldValue { queueSearch(debounce: false) } }
    }
    public private(set) var items: [ResearchSearchItem] = []
    public private(set) var meta: ResearchMeta?
    public private(set) var isSearching = false
    public private(set) var error: String?
    public private(set) var searchedQuery: String?
    public var isOpen: Bool {
        let current = query
        return current.count >= minLength && !searchText.isEmpty && searchedQuery == current
    }
    @ObservationIgnored private let service: any ResearchService
    @ObservationIgnored private let cache: ResearchReadCache
    @ObservationIgnored private let source: ResearchSearchSource
    @ObservationIgnored private let trim: Bool
    @ObservationIgnored private let minLength: Int
    @ObservationIgnored private let debounceNanoseconds: UInt64
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    private var query: String { trim ? searchText.trimmingCharacters(in: .whitespacesAndNewlines) : searchText }
    public init(
        service: any ResearchService, source: ResearchSearchSource, trim: Bool = true, minLength: Int = 1,
        cache: ResearchReadCache? = nil, debounceMilliseconds: Int = 300
    ) {
        self.service = service
        self.source = source
        self.trim = trim
        self.minLength = minLength
        self.cache = cache ?? ResearchReadCache()
        debounceNanoseconds = UInt64(max(0, debounceMilliseconds)) * 1_000_000
    }
    private func queueSearch(debounce: Bool = true) {
        cancel()
        items = []
        meta = nil
        error = nil
        searchedQuery = nil
        let text = query
        guard text.count >= minLength else { return }
        let generation = revision
        task = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(nanoseconds: debounceNanoseconds) } catch { return }
            guard generation == revision, text == query else { return }
            searchedQuery = text
            if !isOnline {
                if let result = cache.cached(
                    key: ResearchReadKey.search(source: source, query: text),
                    as: ResearchSnapshot<ResearchSearchData>.self)
                {
                    items = result.data.items
                    meta = source == .research ? result.meta : nil
                }
                return
            }
            isSearching = true
            defer { if generation == revision { isSearching = false } }
            do {
                let service = service
                let source = source
                let result: ResearchSnapshot<ResearchSearchData> = try await cache.request(
                    key: ResearchReadKey.search(source: source, query: text), freshFor: 60
                ) {
                    if source == .research { return try await service.researchSearch(query: text) }
                    return try await ResearchSnapshot(data: service.marketSearch(query: text))
                }
                guard generation == revision, text == query else { return }
                items = result.data.items
                meta = source == .research ? result.meta : nil
            } catch { if generation == revision, text == query { self.error = error.localizedDescription } }
        }
    }
    public func clear() {
        searchText = ""
        cancel()
        items = []
        meta = nil
        error = nil
        searchedQuery = nil
    }
    public func cancel() {
        revision = UUID()
        task?.cancel()
        task = nil
        isSearching = false
    }
    public func invalidate() {
        cache.invalidate(prefix: "[\"search\"")
        queueSearch()
    }
}
