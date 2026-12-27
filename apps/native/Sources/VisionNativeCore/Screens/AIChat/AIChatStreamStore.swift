public import Foundation
import Observation

/// App-lifetime streams and conversation cache; page navigation never cancels a turn.
@MainActor @Observable public final class AIChatStreamStore: Sendable {
    public private(set) var snapshots: [AiConversationID: AIChatStreamSnapshot] = [:]
    public private(set) var details: [AiConversationID: AIChatConversationDetail] = [:]
    public private(set) var detailDates: [AiConversationID: Date] = [:]
    public private(set) var activeIDs: [AiConversationID] = []
    /// Membership changes independently from token text, so history does not observe token batches.
    public private(set) var messageAdditions: [AiConversationID: [AIChatMessage]] = [:]
    public var didInvalidate: (@MainActor (AiConversationID) async -> Void)?
    public var didError: (@MainActor (any Error) -> Void)?
    /// A turn ended with an answer.
    @ObservationIgnored public var didAnswer: (@MainActor (AiConversationID) -> Void)?
    @ObservationIgnored private let service: any AIChatService
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var tasks: [AiConversationID: Task<AIChatComplete, any Error>] = [:]
    @ObservationIgnored private var generations: [AiConversationID: UUID] = [:]
    @ObservationIgnored private var revisions: [AiConversationID: Int] = [:]
    @ObservationIgnored private var detailUse: [AiConversationID: Int] = [:]
    @ObservationIgnored private var useCounter = 0
    @ObservationIgnored private let detailCapacity: Int
    @ObservationIgnored private let detailByteBudget: Int
    @ObservationIgnored private(set) var detailBytes: [AiConversationID: Int] = [:]
    public var selectedID: AiConversationID? { didSet { markUsed(selectedID); trimDetails() } }
    /// Tokens not yet published to observers (`scheduleEmit`, aiChatStreamStore.ts): the
    /// transcript re-renders at most once a frame, not once per streamed token.
    @ObservationIgnored private var pendingDrafts: [AiConversationID: String] = [:]
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// The frame the token notifications coalesce to (`FALLBACK_FRAME_MS`).
    static let frameInterval: Duration = .milliseconds(16)
    public init(service: any AIChatService, detailCapacity: Int = 8, detailByteBudget: Int = 8 * 1024 * 1024, now: @escaping @Sendable () -> Date = { Date() }) {
        self.service = service
        self.detailCapacity = max(1, detailCapacity)
        self.detailByteBudget = max(1, detailByteBudget)
        self.now = now
    }
    /// The current state, pending tokens included: only the notification is deferred, so a read
    /// never lags (`getState`).
    public func snapshot(id: AiConversationID?) -> AIChatStreamSnapshot {
        guard let id else { return .init() }
        guard let pending = pendingDrafts[id] else { return snapshots[id] ?? .init() }
        var current = snapshots[id] ?? .init()
        current.assistantDraft += pending
        return current
    }
    public func revision(id: AiConversationID) -> Int { revisions[id] ?? 0 }
    public func cache(_ detail: AIChatConversationDetail, date: Date? = nil) {
        let id = detail.conversation.id
        details[id] = detail
        detailDates[id] = date ?? now()
        // Encoded size is a repeatable proxy, not an assertion about Swift heap allocation.
        detailBytes[id] = (try? APIBody.encode(detail).count) ?? detailByteBudget
        markUsed(id)
        trimDetails()
    }
    private func markUsed(_ id: AiConversationID?) {
        guard let id else { return }
        useCounter += 1
        detailUse[id] = useCounter
    }
    /// Selected details and active/retry turns are source state, not disposable cache entries.
    private func trimDetails() {
        while details.count > detailCapacity || detailBytes.values.reduce(0, +) > detailByteBudget {
            let candidate = details.keys.filter {
                $0 != selectedID && tasks[$0] == nil && snapshots[$0] == nil
            }.min { (detailUse[$0] ?? 0) < (detailUse[$1] ?? 0) }
            guard let candidate else { return }
            details[candidate] = nil
            detailDates[candidate] = nil
            detailUse[candidate] = nil
            detailBytes[candidate] = nil
        }
    }
    public func invalidateDetail(id: AiConversationID) { detailDates[id] = nil }
    public func remove(id: AiConversationID) {
        details[id] = nil
        detailDates[id] = nil
        detailUse[id] = nil
        detailBytes[id] = nil
        clear(id: id)
    }
    public func clear(id: AiConversationID) {
        pendingDrafts[id] = nil
        generations[id] = UUID()
        tasks[id] = nil
        snapshots[id] = nil
        synchronizeActiveIDs()
    }
    public func stop(id: AiConversationID) {
        flushDrafts()
        generations[id] = UUID()
        tasks[id]?.cancel()
        tasks[id] = nil
        if var current = snapshots[id], current.isStreaming {
            current.end(.stopped)
            snapshots[id] = current
        }
        synchronizeActiveIDs()
    }
    private func synchronizeActiveIDs() {
        let additions = snapshots.mapValues { ($0.userMessage.map { [$0] } ?? []) + $0.toolMessages }
        if additions != messageAdditions { messageAdditions = additions }
        let continuing = activeIDs.filter { snapshots[$0]?.isStreaming == true }
        activeIDs =
            continuing
            + snapshots.keys.filter { snapshots[$0]?.isStreaming == true && !continuing.contains($0) }.sorted()
        trimDetails()
    }
    private func touch(_ id: AiConversationID) { revisions[id, default: 0] += 1 }
    /// Publishes the buffered tokens; any other change publishes them first, as a synchronous
    /// `emit` delivers what a pending token frame would have.
    private func flushDrafts() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingDrafts.isEmpty else { return }
        let pending = pendingDrafts
        pendingDrafts = [:]
        var opened = false
        for (id, delta) in pending {
            opened = opened || snapshots[id] == nil
            snapshots[id, default: .init()].assistantDraft += delta
        }
        // More text of a known turn changes no message, no active turn and no cached detail.
        if opened { synchronizeActiveIDs() }
    }
    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: Self.frameInterval)
            guard !Task.isCancelled else { return }
            self?.flushDrafts()
        }
    }
    private func merge(_ message: AIChatMessage, id: AiConversationID) {
        guard var detail = details[id], !detail.messages.contains(where: { $0.id == message.id }) else { return }
        // The encoded list grows by the message and its comma.
        if let bytes = detailBytes[id], let added = try? APIBody.encode(message).count {
            detailBytes[id] = bytes + added + (detail.messages.isEmpty ? 0 : 1)
        } else {
            detailBytes[id] = detailByteBudget
        }
        detail.messages.append(message)
        details[id] = detail
    }
    public func send(_ request: AIChatSendRequest) async {
        let id = request.conversationID
        let generation = UUID()
        flushDrafts()
        generations[id] = generation
        tasks[id]?.cancel()
        // The backend drops the tool results of the attempt before, which this one makes again.
        if request.retryLastTurn, let detail = details[id],
            let question = detail.messages.lastIndex(where: { $0.role == .user })
        {
            let kept = detail.messages.enumerated().filter { $0.offset <= question || $0.element.role != .tool }
            cache(.init(conversation: detail.conversation, messages: kept.map(\.element)), date: detailDates[id])
        }
        var initial = AIChatStreamSnapshot()
        initial.begin()
        initial.lastRequest = request
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        initial.userMessage = try? AIChatMessage(
            raw: .object([
                "id": .string("__optimistic_user__" + UUID().uuidString),
                "role": .string(OpenAPI.AiMessage.Role.user.rawValue),
                "content": .string(request.message), "createdAt": .string(formatter.string(from: now())),
            ]))
        snapshots[id] = initial
        touch(id)
        synchronizeActiveIDs()
        let service = service
        let task = Task { [self] in
            try await service.chatStream(request) { [weak self] event in
                await self?.receive(event, id: id, generation: generation)
            }
        }
        tasks[id] = task
        do {
            _ = try await task.value
            guard generations[id] == generation else { return }
            flushDrafts()
            snapshots[id] = nil
            tasks[id] = nil
            synchronizeActiveIDs()
        } catch {
            guard generations[id] == generation else { return }
            flushDrafts()
            tasks[id] = nil
            if Self.isAlreadyComplete(error) {
                snapshots[id] = nil
                synchronizeActiveIDs()
                do {
                    let detail = try await service.chatConversation(id: id)
                    guard generations[id] == generation else { return }
                    cache(detail)
                } catch {}  // lint:allow discarded-error the normal read after it shows any failure
                await didInvalidate?(id)
                return
            }
            var current = snapshots[id] ?? initial
            let message = error.localizedDescription
            current.end((error as? AIChatStreamError) == .timedOut ? .timedOut(message) : .interrupted(message))
            snapshots[id] = current
            synchronizeActiveIDs()
            didError?(error)
        }
    }
    private static func isAlreadyComplete(_ error: any Error) -> Bool {
        // lint:allow string-literal-compare the code the turn answers with
        if case .terminal(_, let code) = error as? AIChatStreamError { return code == "TURN_ALREADY_COMPLETE" }
        return false
    }
    private func receive(_ event: AIChatEvent, id: AiConversationID, generation: UUID) async {
        guard generations[id] == generation else { return }
        if case .token(let delta) = event {
            pendingDrafts[id, default: ""] += delta
            scheduleFlush()
            return
        }
        flushDrafts()
        var current = snapshots[id] ?? .init()
        switch event {
        case .userMessage(let message):
            current.userMessage = message
            merge(message, id: id)
            touch(id)
        case .token: return
        case .answerRestarted: current.assistantDraft = ""
        case .toolResult(let message):
            current.toolMessages.append(message)
            merge(message, id: id)
            touch(id)
        case .error(let detail, _):
            current.end(.interrupted(detail))
        case .toolCall: return
        case .complete(let payload):
            if let existing = details[id] {
                var messages = existing.messages
                var seen = Set(messages.map(\.id))
                let additions =
                    (current.userMessage.map { $0.isOptimistic ? [] : [$0] } ?? []) + current.toolMessages
                    + (payload.assistantMessage.map { [$0] } ?? [])
                for message in additions where seen.insert(message.id).inserted { messages.append(message) }
                cache(.init(conversation: payload.conversation ?? existing.conversation, messages: messages))
            }
            touch(id)
            snapshots[id] = nil
            synchronizeActiveIDs()
            EventTask.start { await self.didInvalidate?(id) }
            didAnswer?(id)
            return
        }
        snapshots[id] = current
        synchronizeActiveIDs()
    }
}
