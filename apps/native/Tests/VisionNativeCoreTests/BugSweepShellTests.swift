import Foundation
import Testing
@testable import VisionNativeCore

/// Regression tests for the runtime, backup, settings and shell part of the Swift bug sweep
/// (A15 and A16 findings).
@MainActor
@Suite struct BugSweepShellTests {
    // MARK: - A15-2

    /// A save the closed database refused (a backup runs) does not block the ones after it.
    @Test func aSaveDuringABackupDoesNotBlockTheNextOne() async throws {
        let service = SettingsDuringBackup()
        let settings = NativeSettingsPersistence(service: service)
        _ = try await settings.read(.appSettings)
        await service.fail(with: .backendUnavailable)
        await #expect(throws: APIError.self) { try await settings.save(.appSettings, value: .string("a")) }
        _ = try await settings.save(.appSettings, value: .string("b"))
        #expect(await service.saved == [.string("b")])
        // Any other failure leaves the stored value unknown: the key waits for a reload (ADR-173).
        await service.fail(with: .network("lost"))
        await #expect(throws: APIError.self) { try await settings.save(.appSettings, value: .string("c")) }
        await #expect(throws: APIError.self) { try await settings.save(.appSettings, value: .string("d")) }
        #expect(await service.saved == [.string("b")])
    }

    @Test func aBackupSettingSavedDuringABackupDoesNotBlockTheNextOne() async throws {
        let transport = SettingsDuringBackup()
        let writer = SettingsWriter(transport: transport)
        let base = try #require(URL(string: "http://localhost:41000"))
        await writer.loaded(.backupSettings, data: .object(["expected": .object(["exists": .bool(false)])]))
        await transport.fail(with: .backendUnavailable)
        await #expect(throws: APIError.self) { try await writer.save(.backupSettings, value: .int(1), baseURL: base) }
        _ = try await writer.save(.backupSettings, value: .int(2), baseURL: base)
        #expect(await writer.baseline(.backupSettings) == .object(["exists": .bool(true), "value": .int(2)]))
    }

    // MARK: - A15-3

    @Test func openLogsOpensTheFolderTheLogIsWrittenTo() {
        for variant in [NativeVariant.standard, .demo] {
            let supervisor = RuntimeSupervisor.live(
                environment: [:], homeDirectory: "/Users/demo", resourcesDirectory: nil, allowPayloadOverride: false,
                variant: variant)
            #expect(
                supervisor.logsDirectory + "/main.log"
                    == RuntimeSupervisor.logPath(variant: variant, homeDirectory: "/Users/demo"))
            #expect(supervisor.logsDirectory == "\(variant.userDataDirectory(homeDirectory: "/Users/demo"))/logs")
        }
    }

    // MARK: - A15-5, A15-6

    @Test func aRestoreTriesThePassphraseAsTypedAndAsStored() {
        #expect(BackupService.passphraseCandidates("correct horse ") == ["correct horse ", "correct horse"])
        #expect(BackupService.passphraseCandidates("a b") == ["a b"])
        #expect(BackupService.passphraseCandidates("  ") == ["  "])
    }

    private struct SilentKeychain: PassphraseStore {
        func read() throws -> String? { nil }
        func write(_ passphrase: String) throws {}
        func delete() throws {}
        func contains() throws -> Bool { throw KeychainError(status: -25_308) }
    }

    /// A Keychain that does not answer is not a Keychain without a passphrase.
    @Test func aKeychainThatDoesNotAnswerStopsAnUnencryptedBackup() async throws {
        let directory = try makeBackupScratchDirectory()
        defer { BackupFiles.remove(directory) }
        let service = BackupService(
            context: BackupContext(
                environment: [:], appVersion: "2.0.0", userDataDirectory: directory, homeDirectory: directory,
                appName: "Vision Native", temporaryDirectory: directory),
            settings: FakeBackupSettings(), runtimeProvider: { nil }, passphraseStoreFactory: { _ in SilentKeychain() },
            logger: RecordingLog())
        await #expect(throws: BackupFailure(BackupPassphrase.unreadableMessage)) {
            _ = try await service.encryptingPassphrase()
        }
        #expect(await service.encryptionStatus().hasStoredPassphrase)
    }

    // MARK: - A15-7

    private static let source = "/Users/demo/Restore/db.sqlite3"

    private func copies(_ harness: Harness) throws -> [String] {
        try harness.fileSystem.contentsOfDirectory(testUserData)
            .filter { $0.hasPrefix("database.failed-") || $0.hasPrefix("database.restore-") }
    }

    /// Rolled back restores leave the newest copy only, and the data in use stays.
    @Test func onlyTheNewestFailedRestoreIsKept() async throws {
        let harness = try Harness()
        let live = harness.installDatabase(body: "live")
        harness.fileSystem.addFile("\(testUserData)/database.restore-1-aa/vision.sqlite3", "interrupted")
        let runtime = try harness.makeRuntime()
        for attempt in 1...3 {
            harness.fileSystem.addFile(Self.source, sqliteDatabase(userVersion: 3, body: "restored \(attempt)"))
            _ = try await runtime.activateRestoredDatabase(
                Self.source, expectedSchemaVersion: nil, expectedSha256: nil)
            try await runtime.rollbackDatabaseSwitch(nil)
        }
        let kept = try copies(harness)
        #expect(kept.count == 1)
        let name = try #require(kept.first)
        #expect(
            try harness.fileSystem.readFile("\(testUserData)/\(name)/vision.sqlite3")
                == sqliteDatabase(userVersion: 3, body: "restored 3"))
        #expect(try harness.fileSystem.readFile(harness.layout.database) == live)
    }

    /// While the database in use does not pass its check, every copy stays.
    @Test func noCopyGoesWhileTheDatabaseInUseIsDamaged() async throws {
        let harness = try Harness()
        harness.installDatabase(body: "live")
        harness.fileSystem.addFile("\(testUserData)/database.failed-1-aa/vision.sqlite3", "older")
        harness.fileSystem.addFile(Self.source, sqliteDatabase(userVersion: 3, body: "restored"))
        let runtime = try harness.makeRuntime()
        let token = try await runtime.activateRestoredDatabase(
            Self.source, expectedSchemaVersion: nil, expectedSha256: nil
        ).switchToken
        harness.fileSystem.addFile("\(token.previousDirectory)/vision.sqlite3", "damaged")
        try await runtime.rollbackDatabaseSwitch(nil)
        #expect(try copies(harness).count == 2)
    }

    // MARK: - A16-1

    @Test func aConversionWithoutARateHasNoAnswer() async {
        let rates = OpenAPI.ExchangeRates(
            totalRates: 1,
            rates: [.init(currency: "USD", rateToEur: 0.5, rateDate: "2026-01-01", fetchedAt: "2026-01-01T00:00:00Z")],
            source: .database, isStale: false)
        func answer(_ query: String) async -> String? {
            await NativePaletteCalculator.answer(
                query: query, format: .us, currency: "EUR", decimals: 2, readRates: { rates })?.text
        }
        #expect(await answer("500000 vnd") == nil)
        #expect(await answer("100 usd in jpy") == nil)
        #expect(await answer("12 max") == nil)
        #expect(await answer("100 usd") == "€50.00")
    }

    // MARK: - A16-2

    @Test func theTransferQuestionFollowsTheFormatsAndHiddenBalances() {
        let first = TransactionRow(TxFixture.wire(id: 1, date: "2026-11-03", amount: Decimal(-12_505) / 10))
        let second = TransactionRow(TxFixture.wire(id: 2, date: "2026-11-04", amount: Decimal(12_505) / 10))
        let settings = NativeAppSettings(dateFormat: .dayMonthYearSlash, numberFormat: .eu)
        let shown = BalancePrivacy.revealed {
            TransactionsModel.transferVariables(first, second, settings: settings)
        }
        #expect(shown["firstAmount"] == "-1.250,50" && shown["secondAmount"] == "1.250,50")
        #expect(shown["firstDate"] == VisionFormat.appDate("2026-11-03", format: .dayMonthYearSlash))
        let hidden = BalancePrivacy.$override.withValue(true) {
            TransactionsModel.transferVariables(first, second, settings: settings)
        }
        #expect(hidden["firstAmount"] == BalancePrivacy.mask && hidden["secondAmount"] == BalancePrivacy.mask)
    }

    // MARK: - A16-3

    private func shell(_ imports: ImportsModel) -> NativeShellModel {
        NativeShellModel(
            strings: ImportFixture.strings, theme: ThemeSelection(appearance: .light),
            exchangeRates: ExchangeRatesModel(service: FakeExchangeRatesService()), admin: AdminFixture.screens(),
            planned: PlannedFixture.idleModel(), imports: imports, transactions: TransactionsFixture.idleModel(),
            accounts: AccountsFixture.idleModel(), categories: CategoriesFixture.idleModel(),
            recipients: RecipientsFixture.idleModel(), nativeIntents: .stopped(),
            loadSettings: { NativeAppSettings() })
    }

    /// A file opened while another import runs is there when that import ends.
    @Test func aFileOpenedDuringAnImportComesWhenItEnds() async {
        let service = FakeImportService()
        let gate = CallGate()
        await service.holdStream(gate)
        await service.scriptStream(
            [ImportProgress(phase: .parsing, percent: 5)], .success(.completed(ImportFixture.completion)))
        let imports = ImportFixture.model(service)
        let shell = shell(imports)
        shell.show("/import")
        await shell.settingsSettled()
        await imports.appear(strings: ImportFixture.strings)
        shell.nativeIntentConsumerDidBecomeReady(for: .importExport)
        imports.chooseFile(ImportFixture.file())
        imports.selectSource(.adapter("kbc"))
        let running = Task { await imports.startImport(strings: ImportFixture.strings) }
        while imports.progress?.phase != .parsing { await Task.yield() }
        let next = ImportFixture.file("ing.csv")
        #expect(shell.openImportFile(next))
        #expect(imports.file != next)
        gate.open()
        await running.value
        #expect(imports.file == next)
    }

    @Test func aHeldFileOutlivesTheHandoff() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let session = NativeShellIntentCoordinator(now: { clock })
        let lease = session.attach(initialHistory: .init()).lease
        session.enqueue(.openCSV(ImportFixture.file()))
        session.drain(
            for: lease, readiness: .init(document: true, settings: true, onboarding: true, acceptingInput: true)
        ) { _ in }
        session.holdCSV(for: lease)
        clock.addTimeInterval(600)
        #expect(session.consumeCSV(for: lease, consumerReady: true)?.name == "kbc.csv")
    }

    @Test func filesThatWereNotOpenedAreNamed() {
        let shell = shell(ImportFixture.model())
        shell.reportUnopenedFiles(opened: "kbc.csv", waiting: ["ing.csv", "bnp.csv"], refused: ["huge.csv"])
        let notices = shell.notices.visibleEntries.map(\.notice)
        #expect(notices.map(\.key) == ["importPage.toast.oneFile", "importPage.toast.cannotOpen"])
        #expect(notices.first?.variables == ["file": "kbc.csv", "others": "ing.csv, bnp.csv"])
        shell.reportUnopenedFiles(opened: "kbc.csv", waiting: [], refused: [])
        #expect(shell.notices.visibleEntries.count == 2)
    }

    // MARK: - A16-4

    @Test func theWarningAboutOldRatesReturnsAfterAnHour() async {
        let clock = ImportClock()
        let model = ShellFXStatusModel(service: OldRates(), now: { clock.now })
        await model.load()
        #expect(model.shouldShow)
        model.dismiss()
        clock.advance(59 * 60)
        await model.refreshIfStale()
        #expect(!model.shouldShow)
        clock.advance(2 * 60)
        await model.refreshIfStale()
        #expect(model.shouldShow)
        model.dismiss()
        await model.refresh()
        #expect(model.shouldShow)
    }
}

/// Settings reads and writes of which one can fail, as during a backup.
private actor SettingsDuringBackup: NativeSettingsService, SettingsTransport {
    private(set) var saved: [TaxValue] = []
    private var failure: APIError?

    func fail(with error: APIError) { failure = error }

    private func check() throws {
        defer { failure = nil }
        if let failure { throw failure }
    }

    func readNativeSettings() async throws -> NativeSettingsSnapshot { throw APIError.backendUnavailable }
    func readNativeSetting(_ key: SettingKey) async throws -> NativeSettingsRecord { try record(key, .null) }
    func saveNativeSetting(_ key: SettingKey, value: TaxValue, expected: TaxValue) async throws
        -> NativeSettingsRecord
    {
        try check()
        saved.append(value)
        return try record(key, value)
    }
    func nativeSettingsCategories() async throws -> [OpenAPI.CategoryNode] { [] }
    func nativeSettingsRecipients() async throws -> [OpenAPI.Recipient] { [] }

    private func record(_ key: SettingKey, _ value: TaxValue) throws -> NativeSettingsRecord {
        try TaxValue.object([
            "key": .string(key.rawValue), "value": value, "expected": .object(["exists": .bool(false)]),
        ]).decode(NativeSettingsRecord.self)
    }

    func get(_ url: URL) async throws -> HTTPResponse { throw APIError.backendUnavailable }
    func put(_ url: URL, body: Data) async throws -> HTTPResponse {
        try check()
        let value = try JSONValue.parse(body)["value"] ?? .null
        return HTTPResponse(
            status: 200, body: try JSONValue.object(["ok": .bool(true), "data": .object(["value": value])]).serialized())
    }
}

private struct OldRates: ShellNotificationsService {
    func notificationExchangeRates() async throws -> OpenAPI.ExchangeRates {
        OpenAPI.ExchangeRates(totalRates: 0, rates: [], source: .fallback, isStale: true)
    }
    func notificationRefreshExchangeRates() async throws {}
    func notificationUpcoming(start: String, end: String) async throws -> [OpenAPI.PlannedTransaction] { [] }
}
