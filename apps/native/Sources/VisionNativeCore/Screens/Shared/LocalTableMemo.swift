import Foundation

/// Keeps the rows a `LocalTableQuery` produced (searched, filtered and sorted) while the source
/// rows, the query and the caller's context are unchanged. A table asks for its rows on every
/// body pass, and searching and sorting a few thousand rows costs far more than comparing the
/// inputs: equal arrays compare in O(1) while they share a buffer.
public final class LocalTableMemo<Source: Equatable, Context: Equatable, Row> {  // lint:allow public-sendable a memo without a lock: the view that owns it reads it on the main actor
    private var source: Source?
    private var context: Context?
    private var query: LocalTableQuery?
    /// The rows may hold money text, which "Hide balances" changes (ADR-285).
    private var hidden = false
    private var result: [Row] = []
    /// How often the rows were rebuilt, for tests.
    public private(set) var builds = 0

    public init() {}

    /// Lets go of the rows and their inputs, for a screen that releases its data off-page.
    public func reset() {
        source = nil
        context = nil
        query = nil
        result = []
    }

    public func rows(source: Source, context: Context, query: LocalTableQuery, make: () -> [Row]) -> [Row] {
        let hidden = BalancePrivacy.isHidden
        if self.hidden == hidden, let cachedSource = self.source, let cachedContext = self.context, let cachedQuery = self.query,
            cachedQuery == query, cachedContext == context, cachedSource == source
        {
            return result
        }
        let made = make()
        self.hidden = hidden
        self.source = source
        self.context = context
        self.query = query
        result = made
        builds += 1
        return made
    }
}
