public import Foundation
import Observation

/// Automatic backups go to `folder` without a passphrase, and the user has not said yet whether
/// that is fine (ADR-306).
public struct PlainBackupQuestion: Equatable, Sendable {
    public let folder: String
    /// Nothing is written there before the answer: nobody chose the folder and it holds no backup.
    public let isWaiting: Bool

    public init(folder: String, isWaiting: Bool) {
        self.folder = folder
        self.isWaiting = isWaiting
    }
}

/// What the question reads and changes.
@MainActor public struct BackupQuestionActions: Sendable {
    let question: @MainActor () async -> PlainBackupQuestion?
    let setPassphrase: @MainActor (String) async -> PassphraseUpdateResult
    let saveSettings: @MainActor (BackupSettingsValue) async throws -> Void
    let recordChoice: @MainActor () async throws -> Void

    public init(
        question: @escaping @MainActor () async -> PlainBackupQuestion?,
        setPassphrase: @escaping @MainActor (String) async -> PassphraseUpdateResult,
        saveSettings: @escaping @MainActor (BackupSettingsValue) async throws -> Void,
        recordChoice: @escaping @MainActor () async throws -> Void
    ) {
        self.question = question
        self.setPassphrase = setPassphrase
        self.saveSettings = saveSettings
        self.recordChoice = recordChoice
    }
}

/// Asks once what happens to automatic backups without a passphrase. "Decide later" holds until
/// the next start.
@MainActor @Observable public final class BackupQuestionModel: Sendable {
    public enum Choice: String, CaseIterable, Sendable { case passphrase, plain, off }
    public struct Failure: Equatable, Sendable {
        public let key: NativeTextKey
        public let detail: String?
    }

    public private(set) var question: PlainBackupQuestion?
    public private(set) var isPresented = false
    public private(set) var isSaving = false
    public private(set) var failure: Failure?
    public var choice = Choice.passphrase { didSet { if choice != oldValue { failure = nil } } }
    public var passphrase = ""
    public var showsPassphrase = false
    /// The answer is saved. The Settings window reads the backup settings again.
    public var didAnswer: (@MainActor () async -> Void)?
    @ObservationIgnored private let actions: BackupQuestionActions
    @ObservationIgnored private var isPostponed = false
    @ObservationIgnored private var revision = 0

    public init(actions: BackupQuestionActions) {
        self.actions = actions
    }

    public var canConfirm: Bool { !isSaving && (choice != .passphrase || !trimmedPassphrase.isEmpty) }
    private var trimmedPassphrase: String { passphrase.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The folder as the question names it: iCloud Drive, or its path below the home folder.
    public var folderName: String {
        guard let folder = question?.folder else { return "" }
        if folder.contains("/Library/Mobile Documents/com~apple~CloudDocs/") { return "iCloud Drive" }
        let home = NSHomeDirectory() + "/"
        return folder.hasPrefix(home) ? "~/" + folder.dropFirst(home.count) : folder
    }

    /// Shows the question when it is due, and takes it away when Settings answered it meanwhile.
    public func ask() async {
        guard !isPostponed, !isSaving else { return }
        revision += 1
        let asked = revision
        let next = await actions.question()
        guard asked == revision else { return }
        guard let next else {
            close()
            return
        }
        question = next
        guard !isPresented else { return }
        choice = .passphrase
        isPresented = true
    }

    public func postpone() {
        guard isPresented, !isSaving else { return }
        isPostponed = true
        close()
    }

    public func confirm() async {
        guard isPresented, canConfirm, let question else { return }
        revision += 1
        isSaving = true
        failure = nil
        failure = await save(choice, folder: question.folder)
        isSaving = false
        guard failure == nil else { return }
        close()
        await didAnswer?()
    }

    private func save(_ choice: Choice, folder: String) async -> Failure? {
        if choice == .passphrase {
            let result = await actions.setPassphrase(trimmedPassphrase)
            return result.success ? nil : Failure(key: .settingsBackupPassphraseSaveFailed, detail: result.error)
        }
        do {
            // The folder is stored too: without one, the iCloud Drive default turns backups on.
            if choice == .off {
                try await actions.saveSettings(.init(backupDir: folder, backupOnQuit: false, backupDaily: false))
            }
            try await actions.recordChoice()
            return nil
        } catch {
            return Failure(key: .backupQuestionSaveFailed, detail: error.localizedDescription)
        }
    }

    /// The question and the choice stay for the dialog that is on its way out.
    private func close() {
        revision += 1
        isPresented = false
        passphrase = ""
        showsPassphrase = false
        failure = nil
    }
}
