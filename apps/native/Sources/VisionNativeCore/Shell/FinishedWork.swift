/// Work that can outlast the wait in front of the window (ADR-295). When it ends while another app
/// is in front, the Dock icon bounces once and a notification leads back to the result. The text
/// names the work and no data, because it can show on a locked screen.
public enum FinishedWork: Equatable, Sendable {
    /// The local AI model finished its answer in this conversation.
    case answer(AiConversationID)
    /// The investigation is done, or waits for an answer of the user.
    case investigation
    /// The import of a bank statement is done, waits for a review, or failed.
    case statementImport

    /// The notifications to take away once Vision is in front again.
    public static let ids = ["finished-work.answer", "finished-work.investigation", "finished-work.import"]

    /// One notification per kind: a second answer replaces the first.
    public var id: String {
        switch self {
        case .answer: Self.ids[0]
        case .investigation: Self.ids[1]
        case .statementImport: Self.ids[2]
        }
    }

    public var textKey: NativeTextKey {
        switch self {
        case .answer: .finishedWorkAnswer
        case .investigation: .finishedWorkInvestigation
        case .statementImport: .finishedWorkImport
        }
    }

    public var destination: Destination {
        switch self {
        case .answer(let conversation): .aiChat(conversation: conversation, mode: .chat)
        case .investigation: .aiChat(conversation: nil, mode: .investigation)
        case .statementImport: .importExport
        }
    }
}
