import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

@MainActor private final class BackupQuestionFixture {
    static let folder = "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/Vision Native/Backups"
    var question: PlainBackupQuestion? = .init(folder: folder, isWaiting: true)
    var passphrases: [String] = []
    var passphraseError: String?
    var saved: [BackupSettingsValue] = []
    var choicesRecorded = 0
    var recordFails = false
    private(set) var model: BackupQuestionModel

    init() {
        model = BackupQuestionModel(
            actions: .init(
                question: { nil }, setPassphrase: { _ in .init(success: true, available: true) },
                saveSettings: { _ in }, recordChoice: {}))
        model = BackupQuestionModel(
            actions: .init(
                question: { [unowned self] in question },
                setPassphrase: { [unowned self] value in
                    passphrases.append(value)
                    return .init(success: passphraseError == nil, available: true, error: passphraseError)
                },
                saveSettings: { [unowned self] in saved.append($0) },
                recordChoice: { [unowned self] in
                    if recordFails { throw DomainError.notReady }
                    choicesRecorded += 1
                }))
    }
}

@Suite("The question about unencrypted automatic backups") @MainActor
struct BackupQuestionModelTests {
    @Test func aPassphraseIsSavedAndAFailedSaveKeepsTheQuestion() async {
        let fixture = BackupQuestionFixture()
        let model = fixture.model
        await model.ask()
        #expect(model.isPresented && model.choice == .passphrase && !model.canConfirm)
        #expect(model.folderName == "iCloud Drive")
        model.passphrase = "  "
        #expect(!model.canConfirm)
        model.passphrase = " secret "
        fixture.passphraseError = "refused"
        await model.confirm()
        #expect(model.isPresented && model.failure == .init(key: .settingsBackupPassphraseSaveFailed, detail: "refused"))
        #expect(model.passphrase == " secret ")
        fixture.passphraseError = nil
        await model.confirm()
        #expect(!model.isPresented && model.passphrase.isEmpty)
        #expect(fixture.passphrases == ["secret", "secret"])
        #expect(fixture.saved.isEmpty && fixture.choicesRecorded == 0)
    }

    @Test func unencryptedBackupsAreRecordedAndChangeNoSetting() async {
        let fixture = BackupQuestionFixture()
        await fixture.model.ask()
        fixture.model.choice = .plain
        fixture.recordFails = true
        await fixture.model.confirm()
        #expect(fixture.model.isPresented && fixture.model.failure?.key == .backupQuestionSaveFailed)
        fixture.recordFails = false
        await fixture.model.confirm()
        #expect(!fixture.model.isPresented && fixture.choicesRecorded == 1)
        #expect(fixture.saved.isEmpty && fixture.passphrases.isEmpty)
    }

    @Test func noAutomaticBackupsStoresTheFolderSoTheDefaultStaysOff() async throws {
        let fixture = BackupQuestionFixture()
        await fixture.model.ask()
        fixture.model.choice = .off
        await fixture.model.confirm()
        #expect(!fixture.model.isPresented && fixture.choicesRecorded == 1)
        let stored = try #require(fixture.saved.first)
        let effective = BackupSettings.resolved(stored, defaultDirectory: BackupQuestionFixture.folder)
        #expect(effective.backupDir == BackupQuestionFixture.folder)
        #expect(!effective.backupOnQuit && !effective.backupDaily)
    }

    @Test func decideLaterHoldsUntilTheNextStart() async {
        let fixture = BackupQuestionFixture()
        await fixture.model.ask()
        fixture.model.passphrase = "half"
        fixture.model.postpone()
        #expect(!fixture.model.isPresented && fixture.model.passphrase.isEmpty)
        await fixture.model.ask()
        #expect(!fixture.model.isPresented && fixture.choicesRecorded == 0)
    }

    @Test func theShellShowsTheQuestionAndTakesItAwayWhenSettingsAnsweredIt() async {
        let fixture = BackupQuestionFixture()
        let shell = NativeShellModel(
            strings: AccountsFixture.strings, theme: ThemeSelection(appearance: .light),
            notices: NativeNoticeCenter(now: { PlannedFixture.today }, automaticExpiry: false),
            exchangeRates: ExchangeRatesModel(service: FakeExchangeRatesService(rates: [])),
            admin: AdminFixture.screens(), planned: PlannedFixture.idleModel(), imports: ImportFixture.idleModel(),
            transactions: TransactionsFixture.idleModel(), accounts: AccountsFixture.idleModel(),
            categories: CategoriesFixture.idleModel(), recipients: RecipientsFixture.idleModel(),
            backupQuestion: fixture.model, loadSettings: { NativeAppSettings() })
        await shell.askAboutBackups()
        #expect(shell.nativeOverlayKind == .backupQuestion)
        // Settings answered it meanwhile.
        fixture.question = nil
        await shell.askAboutBackups()
        #expect(shell.nativeOverlayKind == nil)

        fixture.question = .init(folder: "/Volumes/NAS", isWaiting: false)
        await shell.askAboutBackups()
        #expect(shell.nativeOverlayKind == .backupQuestion && fixture.model.folderName == "/Volumes/NAS")
        await shell.closeNativeOverlay()
        #expect(shell.nativeOverlayKind == nil)
    }
}
