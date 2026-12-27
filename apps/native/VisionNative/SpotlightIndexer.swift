import CoreSpotlight
import UniformTypeIdentifiers
import VisionNativeCore
import os

/// Puts the names of accounts, payees and categories in Spotlight while Settings › Privacy allows
/// it (`SpotlightEntry`), and takes them out again when it does not.
@MainActor
final class SpotlightIndexer {
    private let service: any PickerDataService
    private let logger: Logger
    /// What Spotlight holds, as far as this launch knows.
    private var indexed: Set<SpotlightEntry>?
    private var work: Task<Void, Never>?

    /// Vision has names in Spotlight, also from an earlier launch.
    private static let hasIndexKey = "spotlight.hasIndex"
    /// More than any real list of payees.
    private static let payeeLimit = 5000

    init(service: any PickerDataService, logger: Logger) {
        self.service = service
        self.logger = logger
    }

    func update(isOn: Bool, strings: ShellStrings) {
        let previous = work
        // lint:allow fire-and-forget-task held, and each run waits for the one before
        work = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                if isOn { try await self.index(strings) } else { try await self.clear() }
            } catch {
                self.logger.warning("[spotlight] \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func clear() async throws {
        guard indexed?.isEmpty == false || UserDefaults.standard.bool(forKey: Self.hasIndexKey) else { return }
        try await Self.replace(with: [], kinds: [:])
        indexed = []
        UserDefaults.standard.removeObject(forKey: Self.hasIndexKey)
    }

    private func index(_ strings: ShellStrings) async throws {
        let entries = Set(
            SpotlightEntry.accounts(try await service.accounts())
                + SpotlightEntry.payees(
                    try await service.recipients(search: nil, limit: Self.payeeLimit).filter(\.isActive))
                + SpotlightEntry.categories(try await service.categories().filter(\.isActive)))
        guard entries != indexed else { return }
        UserDefaults.standard.set(true, forKey: Self.hasIndexKey)
        try await Self.replace(
            with: entries,
            kinds: [
                .account: strings.t(.spotlightAccount), .payee: strings.t(.spotlightPayee),
                .category: strings.t(.spotlightCategory),
            ])
        indexed = entries
    }

    @concurrent private nonisolated static func replace(
        with entries: Set<SpotlightEntry>, kinds: [SpotlightEntry.Kind: String]
    ) async throws {
        let index = CSSearchableIndex.default()
        try await index.deleteAllSearchableItems()
        guard !entries.isEmpty else { return }
        let items = entries.map { entry in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = entry.title
            attributes.contentDescription = kinds[entry.kind]
            let item = CSSearchableItem(
                uniqueIdentifier: entry.link, domainIdentifier: entry.kind.rawValue, attributeSet: attributes)
            // Names stay until they are replaced, not for Spotlight's default month.
            item.expirationDate = .distantFuture
            return item
        }
        try await index.indexSearchableItems(items)
    }
}
