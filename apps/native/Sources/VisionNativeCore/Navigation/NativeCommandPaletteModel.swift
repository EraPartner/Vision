public import Foundation
import Observation

@MainActor @Observable public final class NativeCommandPaletteModel: Sendable {
    public private(set) var isOpen = false
    public var query = "" { didSet { if query != oldValue { schedule() } } }
    public private(set) var recipients: [OpenAPI.Recipient] = []
    public private(set) var quote: ResearchQuote?
    public private(set) var tickerLoading = false
    public private(set) var answer: NativeCommandPaletteAnswer?
    public private(set) var recents: [String] = []
    public private(set) var settings = NativeAppSettings.defaults
    @ObservationIgnored public var onAction: (@MainActor (NativeCommandPaletteAction) -> Void)?
    @ObservationIgnored private let service: any NativeCommandPaletteService
    @ObservationIgnored private let answers: any NativeCommandPaletteAnswers
    @ObservationIgnored private let readRecents: @MainActor () async throws -> String?
    @ObservationIgnored private let writeRecents: @MainActor (String) async throws -> Void
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var visit = UUID()
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var answerRevision = UUID()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var answerTask: Task<Void, Never>?
    @ObservationIgnored private var recentsTask: Task<Void, Never>?
    @ObservationIgnored private var recentWriteTask: Task<Void, Never>?
    @ObservationIgnored private var isRetired = false
    private struct Cached<Value> {
        let value: Value
        let at: Date
    }
    @ObservationIgnored private var recipientCache: [String: Cached<[OpenAPI.Recipient]>] = [:]
    @ObservationIgnored private var quoteCache: [String: Cached<ResearchQuote?>] = [:]
    /// Each typed query adds a cache entry; past this many, the oldest go first.
    static let cacheLimit = 64

    public init(
        service: any NativeCommandPaletteService, answers: any NativeCommandPaletteAnswers,
        readRecents: @escaping @MainActor () async throws -> String? = { nil },
        writeRecents: @escaping @MainActor (String) async throws -> Void = { _ in },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.service = service
        self.answers = answers
        self.readRecents = readRecents
        self.writeRecents = writeRecents
        self.sleep = sleep
        self.now = now
    }

    public var trimmedQuery: String { NativeCommandPaletteQueries.trim(query) }
    public var tickerSymbol: String? { NativeCommandPaletteQueries.ticker(trimmedQuery) }

    public func configure(settings: NativeAppSettings) {
        guard !isRetired else { return }
        guard self.settings != settings else { return }
        let answersChanged =
            self.settings.numberFormat != settings.numberFormat
            || self.settings.defaultCurrency != settings.defaultCurrency
            || self.settings.showDecimalPlaces != settings.showDecimalPlaces
        self.settings = settings
        if isOpen && answersChanged { scheduleAnswer(context: revision, opened: visit, text: trimmedQuery) }
    }

    public func open() {
        guard !isRetired, !isOpen else { return }
        visit = UUID()
        isOpen = true
        let opened = visit
        recents = []
        let precedingWrite = recentWriteTask
        recentsTask = Task { [weak self] in
            guard let self else { return }
            await precedingWrite?.value
            let raw = try? await readRecents()
            guard isOpen, visit == opened, !Task.isCancelled else { return }
            recents = Self.recentPages(raw)
        }
        schedule()
    }

    public func close() {
        isOpen = false
        visit = UUID()
        revision = UUID()
        searchTask?.cancel()
        answerTask?.cancel()
        recentsTask?.cancel()
        query = ""
        recipients = []
        quote = nil
        answer = nil
        tickerLoading = false
    }

    public func activate(_ entry: NativeCommandPaletteEntry) {
        guard !isRetired, isOpen else { return }
        close()
        if case .navigate(let destination) = entry.action {
            // The navigation action can contain a payee or the entire search text.
            // History needs only the public page identity.
            let page: Destination
            if case .transactions = destination { page = .transactions(.init()) } else { page = destination }
            let url = DestinationURL.encode(page)
            if Self.recentPageURLs.contains(url) {
                updateRecents { NativeCommandPaletteQueries.pushing(url, into: $0) }
            }
        }
        onAction?(entry.action)
    }

    /// Forgets the recently opened pages (UI audit #303). The list stays on this device; this
    /// empties it after any pending write, from the palette or from Settings › Privacy.
    public func clearRecents() {
        guard !isRetired else { return }
        recents = []
        updateRecents { _ in [] }
    }

    private static let recentPageURLs = Set(pageGroups(adminMode: true).flatMap(\.pages).map(\.url))

    private static func recentPages(_ raw: String?) -> [String] {
        NativeCommandPaletteQueries.recents(raw).filter { recentPageURLs.contains($0) }
    }

    /// Writes the recents after any earlier write, so updates never overtake each other.
    private func updateRecents(_ change: @escaping @MainActor ([String]) -> [String]) {
        let precedingWrite = recentWriteTask
        recentWriteTask = Task {
            await precedingWrite?.value
            let raw: String? = try? await readRecents()
            let next = change(Self.recentPages(raw))
            if let encoded = try? JSONEncoder().encode(next), let raw = String(data: encoded, encoding: .utf8) {
                try? await writeRecents(raw)  // lint:allow discarded-error recents are a convenience
            }
        }
    }

    /// Accepted navigation history survives ordinary dismissals. The desktop
    /// restore coordinator drains it before replacing frontend storage.
    public func flushRecents() async { await recentWriteTask?.value }

    /// Called after the restore coordinator drains accepted history. A retired
    /// factory graph can never reopen or dispatch another palette action.
    public func retireForReload() {
        isRetired = true
        close()
        onAction = nil
    }

    /// Dynamic answers/search hits are force-mounted, as in cmdk. Navigation/actions
    /// use cmdk's localized label + URL fuzzy score; groups/items keep stable ties.
    public func groups(strings: any Localizing) -> [NativeCommandPaletteGroup] {
        // cmdk scores every item, force-mounted ones included, and orders the groups by their
        // best item (ties keep mount order); force-mounted groups only stay visible at 0. So the
        // ticker, answer, search and Payees groups take part in the ordering too, scored on the
        // `value` strings the web items carry.
        var filtered: [(group: NativeCommandPaletteGroup, score: Double, index: Int)] = []
        func group(
            _ id: String, _ key: String, _ entries: [NativeCommandPaletteEntry],
            value: (NativeCommandPaletteEntry) -> String
        ) {
            guard !entries.isEmpty else { return }
            typealias Scored = (entry: NativeCommandPaletteEntry, score: Double, index: Int)
            var scored: [Scored] = []
            for (index, entry) in entries.enumerated() {
                let score: Double =
                    query.isEmpty ? 1 : NativeCommandPaletteQueries.score(value(entry), query: query)
                scored.append((entry: entry, score: score, index: index))
            }
            scored.sort { (lhs: Scored, rhs: Scored) -> Bool in
                lhs.score == rhs.score ? lhs.index < rhs.index : lhs.score > rhs.score
            }
            let ordered: [NativeCommandPaletteEntry] = scored.map { (item: Scored) in item.entry }
            let built = NativeCommandPaletteGroup(id: id, title: strings.t(key), entries: ordered)
            filtered.append((group: built, score: scored[0].score, index: filtered.count))
        }
        if let tickerSymbol, quote != nil || tickerLoading {
            let symbol = quote?.symbol ?? tickerSymbol
            group(
                "ticker", "commandPalette.market",
                [
                    .init(
                        id: "ticker", title: symbol, symbol: "chart.xyaxis.line",
                        hint: quote == nil ? strings.t(.commandPaletteLookingUp) : nil,
                        action: .navigate(.researchMarketLookup(.init(symbol: symbol))),
                        quote: quote)
                ]
            ) { _ in "market \(symbol) \(self.quote?.name ?? "")" }
        }
        if let answer {
            group(
                "answer", "commandPalette.result",
                [
                    .init(
                        id: "answer", title: answer.text,
                        symbol: answer.kind == .fx ? "arrow.left.arrow.right" : "plus.forwardslash.minus",
                        hint: strings.t(.commandPaletteCopyHint), action: .copy(answer.text))
                ]
            ) { _ in "result \(query)" }
        }
        if trimmedQuery.utf16.count >= 2 {
            group(
                "transaction-search", "commandPalette.actions",
                [
                    .init(
                        id: "transaction-search",
                        title: strings.t(.commandPaletteSearchTransactions, ["q": trimmedQuery]),
                        symbol: "list.bullet.rectangle.portrait", hint: nil,
                        action: .navigate(.transactions(.init(search: trimmedQuery))))
                ]
            ) { _ in "tx-search \(query)" }
        }
        group(
            "recipients", "nav.recipients",
            recipients.map {
                .init(
                    id: "recipient-\($0.id.rawValue)", title: $0.name, symbol: "person.2", hint: nil,
                    action: .navigate(.transactions(.init(filters: RecipientsScreen.transactionsFilters($0)))))
            }
        ) { "recipient \($0.title) \(query)" }
        let pages = Self.pageGroups(adminMode: settings.adminMode).flatMap(\.pages)
        if trimmedQuery.isEmpty {
            group(
                "recent", "commandPalette.recent",
                recents.enumerated().compactMap { index, url in
                    guard let page = pages.first(where: { $0.url == url }) else { return nil }
                    return pageEntry(page, strings: strings, prefix: "recent-\(index)-")
                }
            ) { "recent \($0.title) \(navigationURL($0.action))" }
        }
        for section in Self.pageGroups(adminMode: settings.adminMode) {
            let entries = section.pages.compactMap { pageEntry($0, strings: strings) }
            let ranked = ranked(entries) { $0.title + " " + navigationURL($0.action) }
            if !ranked.isEmpty {
                filtered.append(
                    (
                        .init(id: section.key, title: strings.t(section.key), entries: ranked.map(\.entry)),
                        ranked[0].score, filtered.count
                    ))
            }
        }
        let actions: [NativeCommandPaletteEntry] = [
            .init(
                id: "new", title: strings.t(.shortcutsNewTransaction), symbol: "plus", hint: "N",
                action: .newTransaction),
            .init(id: "light", title: strings.t(.layoutLight), symbol: "sun.max", hint: nil, action: .theme("light")),
            .init(id: "dark", title: strings.t(.layoutDark), symbol: "moon", hint: nil, action: .theme("dark")),
            .init(
                id: "system", title: strings.t(.layoutSystem), symbol: "desktopcomputer", hint: nil,
                action: .theme("system")),
            .init(
                id: "schedule", title: strings.t(.layoutSchedule), symbol: "clock", hint: nil,
                action: .theme("schedule")),
            .init(
                id: "settings", title: strings.t(.layoutSettings), symbol: "gearshape", hint: "⌘,", action: .settings),
            .init(
                id: "shortcuts", title: strings.t(.shortcutsTitle), symbol: "keyboard", hint: "?", action: .shortcuts),
        ]
        let rankedActions = ranked(actions, value: { $0.title })
        if !rankedActions.isEmpty {
            filtered.append(
                (
                    .init(
                        id: "actions", title: strings.t(.commandPaletteActions), entries: rankedActions.map(\.entry)),
                    rankedActions[0].score, filtered.count
                ))
        }
        if !query.isEmpty { filtered.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score } }
        return filtered.map(\.group)
    }

    private static func pageGroups(adminMode: Bool) -> [(key: String, pages: [NavItem])] {
        func items(_ id: NavSectionID) -> [NavItem] { NavigationRegistry.sections.first { $0.id == id }?.items ?? [] }
        var groups = [
            (key: "nav.money", pages: items(.top) + items(.money)),
            (key: "nav.wealth", pages: items(.wealth)),
            (key: "nav.research", pages: items(.research) + NavigationRegistry.footerItems),
        ]
        if adminMode { groups.append((key: "nav.admin", pages: NavigationRegistry.adminSection.items)) }
        return groups
    }

    private func pageEntry(_ page: NavItem, strings: any Localizing, prefix: String = "page-")
        -> NativeCommandPaletteEntry?
    {
        guard let destination = DestinationURL.decode(page.url)?.destination else { return nil }
        return .init(
            id: prefix + page.url, title: strings.t(page.titleKey), symbol: page.symbol,
            hint: page.shortcutKey.map { "G \($0.uppercased())" }, action: .navigate(destination))
    }
    private func navigationURL(_ action: NativeCommandPaletteAction) -> String {
        if case .navigate(let destination) = action { return DestinationURL.encode(destination) }
        return ""
    }
    private func ranked(_ entries: [NativeCommandPaletteEntry], value: (NativeCommandPaletteEntry) -> String)
        -> [(entry: NativeCommandPaletteEntry, score: Double)]
    {
        entries.enumerated().compactMap { index, entry -> (NativeCommandPaletteEntry, Double, Int)? in
            let score = query.isEmpty ? 1 : NativeCommandPaletteQueries.score(value(entry), query: query)
            return score > 0 ? (entry, score, index) : nil
        }.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }.map { (entry: $0.0, score: $0.1) }
    }

    private func schedule() {
        revision = UUID()
        searchTask?.cancel()
        guard !isRetired, isOpen else { return }
        let context = revision
        let opened = visit
        let text = trimmedQuery
        scheduleAnswer(context: context, opened: opened, text: text)
        searchTask = Task { [weak self] in
            guard let self else { return }
            do { try await sleep(.milliseconds(300)) } catch { return }
            guard current(context, opened) else { return }
            async let recipients: Void = loadRecipients(text, context: context, opened: opened)
            async let quote: Void = loadQuote(Self.tickerFor(text), context: context, opened: opened)
            _ = await (recipients, quote)
        }
    }
    private func scheduleAnswer(context: UUID, opened: UUID, text: String) {
        answerRevision = UUID()
        let answerContext = answerRevision
        answerTask?.cancel()
        answer = nil
        let inputs = settings
        answerTask = Task { [weak self] in
            guard let self, !text.isEmpty else { return }
            let value = try? await answers.paletteAnswer(
                query: text, numberFormat: inputs.numberFormat, currency: inputs.defaultCurrency,
                decimals: inputs.showDecimalPlaces)
            guard current(context, opened), answerRevision == answerContext else { return }
            answer = value
        }
    }
    private static func tickerFor(_ query: String) -> String? { NativeCommandPaletteQueries.ticker(query) }
    private func current(_ context: UUID, _ opened: UUID) -> Bool {
        isOpen && revision == context && visit == opened && !Task.isCancelled
    }
    /// Keeps a cache under `cacheLimit` by dropping its oldest entries, so a long session of
    /// palette searches does not keep every answer it ever saw.
    private static func trim<Value>(_ cache: inout [String: Cached<Value>]) {
        guard cache.count >= cacheLimit else { return }
        let oldest = cache.sorted { $0.value.at < $1.value.at }.prefix(cache.count - cacheLimit + 1).map(\.key)
        for key in oldest { cache[key] = nil }
    }
    private func loadRecipients(_ text: String, context: UUID, opened: UUID) async {
        guard current(context, opened) else { return }
        guard text.utf16.count >= 2 else {
            recipients = []
            return
        }
        let cached = recipientCache[text]
        recipients = cached?.value ?? []
        if let cached, now().timeIntervalSince(cached.at) < 30 { return }
        let value = try? await service.paletteRecipients(query: text)
        if let value {
            Self.trim(&recipientCache)
            recipientCache[text] = .init(value: value, at: now())
        }
        guard current(context, opened) else { return }
        recipients = value ?? cached?.value ?? []
    }
    private func loadQuote(_ symbol: String?, context: UUID, opened: UUID) async {
        guard current(context, opened) else { return }
        guard let symbol else {
            quote = nil
            tickerLoading = false
            return
        }
        let cached = quoteCache[symbol]
        quote = cached?.value
        if let cached, now().timeIntervalSince(cached.at) < 30 {
            tickerLoading = false
            return
        }
        tickerLoading = true
        do {
            let value = try await service.paletteQuote(symbol: symbol)
            Self.trim(&quoteCache)
            quoteCache[symbol] = .init(value: value, at: now())
            guard current(context, opened) else { return }
            quote = value
        } catch {
            guard current(context, opened) else { return }
            quote = cached?.value
        }
        tickerLoading = false
    }
}
