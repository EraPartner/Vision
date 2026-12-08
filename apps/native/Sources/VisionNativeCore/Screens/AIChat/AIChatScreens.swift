public import Foundation
import Observation

/// Both workflows remain mounted through mode changes; only a real route exit retires page reads.
@MainActor @Observable public final class AIChatScreens {
    public let chat: AIChatModel
    public let investigation: AIInvestigationModel
    public var isOnline = true { didSet { chat.isOnline = isOnline } }
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var visitRevision = UUID()
    public init(
        client: APIClient, turns: any AIChatTurnStreaming = UnavailableAIChatTurns(),
        documents: any AIResearchDocumentUploading = UnavailableAIResearchDocumentUploads()
    ) {
        chat = AIChatModel(client: client, turns: turns)
        investigation = AIInvestigationModel(service: AIInvestigationClientService(client: client, documents: documents))
    }
    public init(chat: AIChatModel, investigation: AIInvestigationModel) {
        self.chat = chat
        self.investigation = investigation
    }
    public func configure(settings: NativeAppSettings) {
        chat.configure(settings: settings)
        investigation.configure(settings: settings)
    }
    public func load(_ destination: Destination, force: Bool = false) async {
        guard case .aiChat = destination, !Task.isCancelled else { return }
        if !isActive {
            isActive = true
            visitRevision = UUID()
        }
        let visit = visitRevision
        async let transcript: Void = loadChat(destination, visit: visit, force: force)
        async let research: Void = loadInvestigation(visit: visit)
        _ = await (transcript, research)
    }
    public func refresh(_ destination: Destination) async {
        guard case .aiChat = destination, isActive, !Task.isCancelled else { return }
        let visit = visitRevision
        await loadChat(destination, visit: visit, force: false)
        async let transcript: Void = refreshChat(visit: visit)
        async let research: Void = loadInvestigation(visit: visit)
        _ = await (transcript, research)
    }
    private func loadChat(_ destination: Destination, visit: UUID, force: Bool) async {
        guard isActive, visit == visitRevision, !Task.isCancelled,
            case .aiChat(let conversation, let mode) = destination
        else { return }
        await chat.load(conversation: conversation, mode: mode, force: force)
    }
    private func refreshChat(visit: UUID) async {
        guard isActive, visit == visitRevision, !Task.isCancelled else { return }
        await chat.refreshPageReads()
    }
    private func loadInvestigation(visit: UUID) async {
        guard isActive, visit == visitRevision, !Task.isCancelled else { return }
        await investigation.load()
    }
    public func didAppear(_ destination: Destination) async { await load(destination) }
    public func didDisappear() {
        isActive = false
        visitRevision = UUID()
        chat.didDisappear()
        investigation.didDisappear()
    }
    public func invalidate() { chat.invalidate() }
}
