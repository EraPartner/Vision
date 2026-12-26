public import Foundation
import Observation

@MainActor @Observable public final class AIChatModel {
    public private(set) var selectedID: AiConversationID? { didSet { streams.selectedID = selectedID } }
    public private(set) var mode: AIChatMode = .chat
    public var draft = ""
    public var modelOverride: String? = nil { didSet { syncResidency() } }
    public var useTools = true
    /// The `document.visibilityState` of the residency refresh tick: the app is frontmost and active.
    public var isForeground = true { didSet { residency.isForeground = isForeground } }
    public private(set) var conversations: [AIChatConversation] = []
    public private(set) var hasMore = false
    public private(set) var status: AIChatOllamaStatus?
    public private(set) var models: [AIChatOllamaModel] = []
    public private(set) var isLoadingConversations = false
    public private(set) var isLoadingMore = false
    public private(set) var isLoadingDetail = false
    public private(set) var isLoadingStatus = false
    public private(set) var isLoadingModels = false
    public private(set) var isCreating = false
    public private(set) var isRenaming = false
    public private(set) var isDeleting = false
    public private(set) var errors: [String: String] = [:]
    public private(set) var notice: ScreenNotice?
    public let streams: AIChatStreamStore
    /// `useModelResidency`: warms the active model while the screen is open, releases it on leave.
    @ObservationIgnored public let residency: AIChatResidency
    public var didReceiveStatus: (@MainActor (NativeSettingsAIReceipt<AIChatOllamaStatus>) -> Void)?
    public var didReceiveModels: (@MainActor (NativeSettingsAIReceipt<[AIChatOllamaModel]>) -> Void)?
    public var didInvalidateSharedReads: (@MainActor ([String]) -> Void)?
    public var sharedStatusReceipt: NativeSettingsAIReceipt<AIChatOllamaStatus>? {
        guard let status, let statusDate else { return nil }
        return .init(value: status, fetchedAt: statusDate)
    }
    public var sharedModelsReceipt: NativeSettingsAIReceipt<[AIChatOllamaModel]>? {
        guard let modelsDate else { return nil }
        return .init(value: models, fetchedAt: modelsDate)
    }
    public func seedSharedStatus(_ value: AIChatOllamaStatus, fetchedAt: Date) {
        guard statusDate.map({ fetchedAt > $0 }) ?? true else { return }
        statusRevision = UUID()
        isLoadingStatus = false
        status = value
        statusDate = fetchedAt
        errors["status"] = nil
        syncResidency()
    }
    public func seedSharedModels(_ value: [AIChatOllamaModel], fetchedAt: Date) {
        guard modelsDate.map({ fetchedAt > $0 }) ?? true else { return }
        modelRevision = UUID()
        isLoadingModels = false
        models = value
        modelsDate = fetchedAt
        errors["models"] = nil
    }
    public func invalidateSharedAIReads(_ keys: [String]) {
        if keys.contains("ollama-status") {
            statusDate = nil
            statusRevision = UUID()
            isLoadingStatus = false
        }
        if keys.contains("ollama-models") {
            modelsDate = nil
            modelRevision = UUID()
            isLoadingModels = false
        }
    }
    /// The screen's conversation or mode changed: the shell mirrors it with replace.
    public var didReplaceDestination: (@MainActor (Destination) -> Void)?
    public var detail: AIChatConversationDetail? {
        selectedID.flatMap { streams.details[$0] } ?? (selectedID == nil ? nil : placeholderDetail)
    }
    public var streamSnapshot: AIChatStreamSnapshot { streams.snapshot(id: selectedID) }
    public var streamingIDs: [AiConversationID] { streams.activeIDs }
    public var activeModel: String? {
        modelOverride ?? detail?.conversation.model ?? settings.aiDefaultModel ?? status?.defaultModel
    }
    public var composerDisabled: Bool { status?.ok != true }
    public var canSend: Bool {
        !composerDisabled && !streamSnapshot.isStreaming && !isCreating
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.utf16.count <= 4000
    }
    public var statusPollInterval: TimeInterval? {
        if status?.enabled == false { return nil }
        return errors["status"] != nil || status?.ok == false ? 120 : 30
    }
    public var messages: [AIChatMessage] {
        let persisted = detail?.messages ?? []
        var seen = Set(persisted.map(\.id))
        var result = persisted
        for message in selectedID.flatMap({ streams.messageAdditions[$0] }) ?? [] {
            guard !seen.contains(message.id),
                !(message.isOptimistic && persisted.contains { $0.role == .user && $0.content == message.content })
            else { continue }
            result.append(message)
            seen.insert(message.id)
        }
        return result
    }
    @ObservationIgnored private let service: any AIChatService
    @ObservationIgnored private let now: @Sendable () -> Date
    private var settings = NativeAppSettings.defaults
    private var placeholderDetail: AIChatConversationDetail?
    /// The conversation the destination names, as last read or written.
    @ObservationIgnored private var conversation: AiConversationID?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var visit = UUID()
    @ObservationIgnored private var selectionRevision = UUID()
    @ObservationIgnored private var listRevision = UUID()
    @ObservationIgnored private var statusRevision = UUID()
    @ObservationIgnored private var modelRevision = UUID()
    @ObservationIgnored private var listDate: Date?
    @ObservationIgnored private var statusDate: Date?
    @ObservationIgnored private var modelsDate: Date?
    @ObservationIgnored private var pages: [AIChatConversationPage] = []
    @ObservationIgnored private var detailRefreshNeeded = false
    @ObservationIgnored private var listRefreshNeeded = false
    @ObservationIgnored private var noticeID = 0
    @ObservationIgnored private weak var noticeCenter: NativeNoticeCenter?
    @ObservationIgnored private let noticeSource = UUID()
    public init(
        service: any AIChatService, streams: AIChatStreamStore? = nil, now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.service = service
        self.now = now
        residency = AIChatResidency(service: service, sleep: sleep)
        self.streams = streams ?? AIChatStreamStore(service: service, now: now)
        self.streams.didInvalidate = { [weak self] id in
            guard let self else { return }
            self.listDate = nil
            self.streams.invalidateDetail(id: id)
            guard self.isActive else { return }
            async let rail: Void = self.loadConversations(force: true)
            if self.selectedID == id { await self.loadDetail(force: true) }
            await rail
        }
        self.streams.didError = { [weak self] error in self?.showNotice("aiChat.sendFailed", error: error) }
    }
    public convenience init(client: APIClient, turns: any AIChatTurnStreaming = UnavailableAIChatTurns()) {
        self.init(service: AIChatClientService(client: client, turns: turns))
    }
    public func configure(settings: NativeAppSettings) {
        self.settings = settings
        syncResidency()
    }
    /// `useModelResidency(activeModel, status?.ok === true)`, re-evaluated wherever either input can change.
    private func syncResidency() {
        guard isActive else { return }
        residency.update(model: activeModel, ollamaOK: status?.ok == true)
    }
    /// `requested` is the destination's conversation; without one the first streaming
    /// conversation is selected and mirrored.
    public func load(conversation requested: AiConversationID?, mode requestedMode: AIChatMode, force: Bool = false)
        async
    {
        let beginningVisit = !isActive
        if !isActive {
            isActive = true
            visit = UUID()
        }
        conversation = requested
        mode = requestedMode
        let id = requested ?? streams.activeIDs.first
        let selectionChanged = selectedID != id
        if selectionChanged {
            placeholderDetail = detail
            selectedID = id
            selectionRevision = UUID()
            isLoadingDetail = false
        }
        if requested == nil, let id {
            conversation = id
            didReplaceDestination?(.aiChat(conversation: id, mode: mode))
        }
        syncResidency()
        if beginningVisit || force {
            await refreshPageReads(force: force)
        } else if selectionChanged {
            await loadDetail()
        }
    }
    public func refreshPageReads(force: Bool = false) async {
        guard isActive else { return }
        async let rail: Void = loadConversations(force: force)
        async let health: Void = loadStatus(force: force)
        async let transcript: Void = loadDetail(force: force)
        _ = await (rail, health, transcript)
        await loadModels()
    }
    public func setMode(_ mode: AIChatMode) {
        self.mode = mode
        didReplaceDestination?(.aiChat(conversation: conversation, mode: mode))
    }
    public func select(id: AiConversationID?) async {
        guard selectedID != id else { return }
        placeholderDetail = detail
        selectedID = id
        selectionRevision = UUID()
        isLoadingDetail = false
        conversation = id
        didReplaceDestination?(.aiChat(conversation: id, mode: mode))
        syncResidency()
        await loadDetail()
    }
    public func loadStatus(force: Bool = false) async {
        guard isActive, !isLoadingStatus,
            force || statusDate.map({ now().timeIntervalSince($0) >= 15 }) != false
        else {
            return
        }
        let revision = UUID()
        statusRevision = revision
        isLoadingStatus = true
        defer { if revision == statusRevision { isLoadingStatus = false } }
        do {
            let result = try await service.chatStatus()
            guard revision == statusRevision, isActive else { return }
            status = result
            statusDate = now()
            if let receipt = sharedStatusReceipt { didReceiveStatus?(receipt) }
            errors["status"] = nil
            syncResidency()
            if result.ok { await loadModels() }
        } catch { if revision == statusRevision, isActive { errors["status"] = error.localizedDescription } }
    }
    private func loadModels(force: Bool = false) async {
        guard isActive, status?.ok == true, !isLoadingModels,
            force || modelsDate.map({ now().timeIntervalSince($0) >= 60 }) != false
        else { return }
        let revision = UUID()
        modelRevision = revision
        isLoadingModels = true
        defer { if revision == modelRevision { isLoadingModels = false } }
        do {
            let result = try await service.chatModels()
            guard revision == modelRevision, isActive else { return }
            models = result
            modelsDate = now()
            if let receipt = sharedModelsReceipt { didReceiveModels?(receipt) }
            errors["models"] = nil
        } catch { if revision == modelRevision, isActive { errors["models"] = error.localizedDescription } }
    }
    public func retryStatus() async {
        await service.chatInvalidateSharedReads(["ollama-status", "ollama-models"])
        didInvalidateSharedReads?(["ollama-status", "ollama-models"])
        statusDate = nil
        modelsDate = nil
        await loadStatus(force: true)
    }
    public func pollStatus() async { await loadStatus(force: true) }
    private func checkPage(_ page: AIChatConversationPage, offset: Int) throws {
        guard page.offset == offset, page.limit == 50, page.total >= 0, page.items.count <= 50 else {
            throw APIError.invalidRequest("Unexpected conversation page")
        }
    }
    public func loadConversations(force: Bool = false) async {
        if force, isLoadingConversations || isLoadingMore { listRefreshNeeded = true }
        guard isActive, !isLoadingConversations, !isLoadingMore,
            force || listDate.map({ now().timeIntervalSince($0) >= 30 }) != false
        else { return }
        let revision = UUID()
        listRevision = revision
        isLoadingConversations = true
        defer {
            if revision == listRevision {
                isLoadingConversations = false
                if listRefreshNeeded, isActive {
                    listRefreshNeeded = false
                    Task { await loadConversations(force: true) }
                }
            }
        }
        do {
            var refreshed: [AIChatConversationPage] = []
            var offset = 0
            for _ in 0..<max(1, pages.count) {
                let page = try await service.chatConversations(offset: offset)
                try checkPage(page, offset: offset)
                guard revision == listRevision, isActive else { return }
                refreshed.append(page)
                offset = page.offset + page.items.count
                if page.items.isEmpty || offset >= page.total { break }
            }
            pages = refreshed
            publishPages()
            listDate = now()
            errors["conversations"] = nil
        } catch { if revision == listRevision, isActive { errors["conversations"] = error.localizedDescription } }
    }
    private func publishPages() {
        conversations = pages.flatMap(\.items)
        hasMore = pages.last.map { !$0.items.isEmpty && $0.offset + $0.items.count < $0.total } ?? false
    }
    public func loadMore() async {
        guard isActive, hasMore, !isLoadingMore, !isLoadingConversations, let last = pages.last else {
            return
        }
        let revision = listRevision
        let offset = last.offset + last.items.count
        isLoadingMore = true
        defer {
            if revision == listRevision {
                isLoadingMore = false
                if listRefreshNeeded, isActive {
                    listRefreshNeeded = false
                    Task { await loadConversations(force: true) }
                }
            }
        }
        do {
            let page = try await service.chatConversations(offset: offset)
            try checkPage(page, offset: offset)
            guard revision == listRevision, isActive else { return }
            pages.append(page)
            publishPages()
            errors["conversations"] = nil
        } catch { if revision == listRevision, isActive { errors["conversations"] = error.localizedDescription } }
    }
    public func loadDetail(force: Bool = false) async {
        if force, isLoadingDetail { detailRefreshNeeded = true }
        guard isActive, let id = selectedID, !isLoadingDetail else { return }
        if !force, let date = streams.detailDates[id], now().timeIntervalSince(date) < 10 {
            sweep(id: id)
            return
        }
        let revision = selectionRevision
        let sourceRevision = streams.revision(id: id)
        isLoadingDetail = true
        defer {
            if revision == selectionRevision {
                isLoadingDetail = false
                if detailRefreshNeeded, isActive {
                    detailRefreshNeeded = false
                    Task { await loadDetail(force: true) }
                }
            }
        }
        do {
            let result = try await service.chatConversation(id: id)
            guard result.conversation.id == id else { throw APIError.invalidRequest("Wrong conversation identity") }
            guard revision == selectionRevision, selectedID == id, isActive else { return }
            guard sourceRevision == streams.revision(id: id) else {
                detailRefreshNeeded = true
                return
            }
            streams.cache(result)
            placeholderDetail = nil
            errors["detail"] = nil
            sweep(id: id)
            syncResidency()
        } catch { if revision == selectionRevision, isActive { errors["detail"] = error.localizedDescription } }
    }
    private func sweep(id: AiConversationID) {
        let snapshot = streams.snapshot(id: id)
        guard snapshot.isStreaming, let user = snapshot.userMessage, !user.isOptimistic,
            let messages = streams.details[id]?.messages,
            let userIndex = messages.firstIndex(where: { $0.id == user.id }),
            let last = messages.indices.last, last > userIndex, messages[last].role == .assistant
        else { return }
        streams.clear(id: id)
    }
    @discardableResult public func create() async -> AiConversationID? { await create(model: nil) }
    private func create(model: String?) async -> AiConversationID? {
        guard !isCreating else { return nil }
        isCreating = true
        let capturedVisit = visit
        let selection = selectionRevision
        defer { isCreating = false }
        do {
            let result = try await service.chatCreate(model: model)
            streams.cache(result)
            listDate = nil
            if isActive, capturedVisit == visit, selection == selectionRevision {
                await select(id: result.conversation.id)
            }
            if isActive { Task { await loadConversations(force: true) } }
            return result.conversation.id
        } catch {
            listDate = nil
            showNotice("aiChat.createFailed", error: error)
            if isActive { await loadConversations(force: true) }
            return nil
        }
    }
    @discardableResult public func rename(id: AiConversationID, title: String) async -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRenaming, !title.isEmpty, title.utf16.count <= 120 else { return false }
        isRenaming = true
        defer { isRenaming = false }
        do {
            let result = try await service.chatRename(id: id, title: title)
            guard result.id == id else { throw APIError.invalidRequest("Wrong renamed conversation identity") }
            if let previous = streams.details[id] {
                streams.cache(.init(conversation: result, messages: previous.messages))
            }
            listDate = nil
            if isActive { await loadConversations(force: true) }
            return true
        } catch {
            listDate = nil
            showNotice("aiChat.renameFailed", error: error)
            if isActive {
                await loadConversations(force: true)
                if selectedID == id { await loadDetail(force: true) }
            }
            return false
        }
    }
    @discardableResult public func delete(id: AiConversationID) async -> Bool {
        guard !isDeleting else { return false }
        isDeleting = true
        defer { isDeleting = false }
        streams.stop(id: id)
        streams.remove(id: id)
        if selectedID == id { await select(id: nil) }
        do {
            try await service.chatDelete(id: id)
            listDate = nil
            showNotice("aiChat.deleted")
            if isActive { await loadConversations(force: true) }
            return true
        } catch {
            listDate = nil
            showNotice("aiChat.deleteFailed", error: error)
            if isActive { await loadConversations(force: true) }
            return false
        }
    }
    public func send() async {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        let visit = visit
        // No conversation could be made: the question goes back, unless the user typed on or left.
        if await !send(message: text, digest: false), isActive, visit == self.visit, draft.isEmpty { draft = text }
    }
    /// A question that was typed and not sent.
    public var hasUnsentDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public func digest(prompt: String) async {
        guard !composerDisabled, !streamSnapshot.isStreaming else { return }
        _ = await send(message: prompt, digest: true)
    }
    /// False when there is no conversation to send it to.
    private func send(message: String, digest: Bool) async -> Bool {
        let model = activeModel
        let tools = digest ? true : useTools
        let id: AiConversationID
        if let selectedID {
            id = selectedID
        } else {
            guard let created = await create(model: model?.isEmpty == true ? nil : model) else {
                return false
            }
            id = created
        }
        await streams.send(
            .init(conversationID: id, message: message, model: model, useTools: tools, insightsPreCall: digest))
        return true
    }
    public func retryLastTurn() async {
        guard !composerDisabled, !streamSnapshot.isStreaming, var request = streamSnapshot.lastRequest else { return }
        request.retryLastTurn = true
        await streams.send(request)
    }
    public func stop() { if let selectedID { streams.stop(id: selectedID) } }
    public func invalidate() {
        listDate = nil
        statusDate = nil
        modelsDate = nil
    }
    public func didDisappear() {
        isActive = false
        // The effect cleanup of `useModelResidency`: release the model this page warmed.
        residency.stop()
        visit = UUID()
        selectionRevision = UUID()
        listRevision = UUID()
        statusRevision = UUID()
        modelRevision = UUID()
        isLoadingConversations = false
        isLoadingMore = false
        isLoadingDetail = false
        isLoadingStatus = false
        isLoadingModels = false
        detailRefreshNeeded = false
        listRefreshNeeded = false
        draft = ""
        modelOverride = nil
        useTools = true
        selectedID = nil
        placeholderDetail = nil
        mode = .chat
    }
    private func showNotice(_ key: String, error: (any Error)? = nil) {
        noticeID += 1
        notice = .init(
            id: noticeID, kind: error == nil ? .success : .error, key: key, detail: error?.localizedDescription)
        if let notice {
            noticeCenter?.publish(notice, source: noticeSource, clear: { [weak self] in self?.clearNotice(notice.id) })
        }
    }
    public func attachNotices(_ center: NativeNoticeCenter) { noticeCenter = center }
    public func clearNotice(_ id: Int) { if notice?.id == id { notice = nil } }
}
