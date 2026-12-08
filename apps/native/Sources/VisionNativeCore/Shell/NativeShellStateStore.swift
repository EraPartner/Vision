public import Foundation

/// The shell's per-device settings (`NativeShellState`) and its in-session values, persisted as
/// `raw-state.json` in the runtime directory. A missing file is an empty store, and the file is
/// written on the first change. A file that cannot be read is never replaced by an empty one.
///
/// Version 2 of the file is `{ version, settings, retainedLegacyValues }`. A version 1 file (the
/// settings under their legacy names, `{ version, localValues }`) is read through
/// `LegacyLocalStateCodec` and rewritten as version 2 on the next change; until then it stays
/// readable by earlier app versions.
///
/// The host owns admission, restore drains and generation fences around this store.
public actor NativeShellStateStore: Sendable {
    public enum StoreError: Error, Equatable, Sendable {
        case invalidPersistenceURL, unsupportedVersion
    }

    /// Values that last for one app session and are never persisted or backed up.
    public enum SessionKey: String, CaseIterable, Sendable {
        case portfolioSession = "vision.portfolio-import.latest-session.v1"
        case portfolioReview = "vision.portfolio-import.latest-review-settings.v1"
        case dashboardArrival = "vision.dashboardArrivalSeen"
    }

    /// Both closures execute synchronously inside this actor: the durable commit
    /// finishes before memory advances. Injected save implementations must offer
    /// the same all-or-nothing replacement contract as the default atomic write.
    public struct Persistence: Sendable {
        public let load: @Sendable (URL) throws -> Data?
        public let save: @Sendable (Data, URL) throws -> Void

        public init(
            load: @escaping @Sendable (URL) throws -> Data?,
            save: @escaping @Sendable (Data, URL) throws -> Void
        ) {
            self.load = load
            self.save = save
        }

        /// The caller must provide an existing parent directory. There is no
        /// inferred Application Support path.
        public static let atomicFile = Persistence(
            load: { url in
                do { return try Data(contentsOf: url) } catch {
                    let failure = error as NSError
                    if failure.domain == NSCocoaErrorDomain, failure.code == NSFileReadNoSuchFileError { return nil }
                    throw error
                }
            },
            save: { data, url in try data.write(to: url, options: .atomic) }
        )
    }

    /// A backup's settings under their legacy names.
    public struct BackupSnapshot: Codable, Equatable, Sendable {
        public let keys: [String: String]
    }

    static let currentVersion = 2

    private struct Document: Codable {
        var version = NativeShellStateStore.currentVersion
        var settings: NativeShellState
        /// Legacy entries the settings have no place for, kept verbatim for backups.
        var retainedLegacyValues: [String: String]
    }

    private struct VersionProbe: Decodable {
        let version: Int
    }

    /// Version 1. Files written while the app still captured browser storage carry extra fields
    /// (`source`, `migrationCaptureID`, `startedEmpty`); decoding ignores them.
    private struct VersionOne: Decodable {
        let localValues: [String: String]
    }

    private let persistenceURL: URL
    private let persistence: Persistence
    private var document: Document
    private var sessionValues: [SessionKey: String] = [:]

    /// An absent file is an empty store. Corruption or an unknown version throws and leaves
    /// the file untouched: none of those cases silently becomes an empty database.
    /// The host must retain a single writer instance for each persistence URL.
    public init(persistenceURL: URL, persistence: Persistence = .atomicFile) throws {
        guard persistenceURL.isFileURL else { throw StoreError.invalidPersistenceURL }
        self.persistenceURL = persistenceURL
        self.persistence = persistence
        guard let data = try persistence.load(persistenceURL) else {
            document = Document(settings: NativeShellState(), retainedLegacyValues: [:])
            return
        }
        let decoder = JSONDecoder()
        switch try decoder.decode(VersionProbe.self, from: data).version {
        case 1:
            var settings = NativeShellState()
            var retained: [String: String] = [:]
            LegacyLocalStateCodec.apply(
                try decoder.decode(VersionOne.self, from: data).localValues, to: &settings, retained: &retained)
            document = Document(settings: settings, retainedLegacyValues: retained)
        case Self.currentVersion:
            document = try decoder.decode(Document.self, from: data)
        default:
            throw StoreError.unsupportedVersion
        }
    }

    public var settings: NativeShellState { document.settings }

    /// Nil means absent; empty strings and the literal string "null" remain values.
    public func text(_ field: NativeShellState.TextField) -> String? {
        document.settings[text: field]
    }

    /// `nil` removes the setting.
    public func setText(_ value: String?, for field: NativeShellState.TextField) throws {
        var next = document
        next.settings[text: field] = value
        next.retainedLegacyValues[LegacyLocalStateCodec.legacyKey(for: field)] = nil
        try commit(next)
    }

    public var backupReminderDismissed: Bool { document.settings.backupReminderDismissed == true }

    public func setBackupReminderDismissed(_ dismissed: Bool) throws {
        var next = document
        next.settings.backupReminderDismissed = dismissed ? true : nil
        next.retainedLegacyValues[LegacyLocalStateCodec.backupReminderKey] = nil
        try commit(next)
    }

    /// Session lifetime belongs to this store instance, not a shell graph. A graph
    /// rebuild can reuse it; a new app session starts a new instance.
    public func sessionValue(for key: SessionKey) -> String? {
        sessionValues[key]
    }

    public func setSessionValue(_ value: String?, for key: SessionKey) {
        sessionValues[key] = value
    }

    /// Every persisted setting under its legacy name, including retained entries.
    public func legacyValues() -> [String: String] {
        LegacyLocalStateCodec.encode(document.settings, retained: document.retainedLegacyValues)
    }

    /// The settings a backup carries (`LegacyLocalStateCodec.backupKeys`). Session values never
    /// participate in persistence.
    public func backupSnapshot() -> BackupSnapshot {
        BackupSnapshot(keys: legacyValues().filter { LegacyLocalStateCodec.backupKeys.contains($0.key) })
    }

    /// A restored backup's entries, already converted to text. Omitted settings remain
    /// untouched, and names without a setting are retained exactly.
    public func applyRestoredLocalValues(_ values: [String: String]) throws {
        var next = document
        LegacyLocalStateCodec.apply(values, to: &next.settings, retained: &next.retainedLegacyValues)
        try commit(next)
    }

    private func commit(_ next: Document) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try persistence.save(try encoder.encode(next), persistenceURL)
        document = next
    }
}
