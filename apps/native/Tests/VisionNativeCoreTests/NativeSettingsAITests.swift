import Foundation
import Observation
import Testing

@testable import VisionNativeCore

@MainActor @Suite("AI Settings source preferences, shared receipts and mutation authority")
struct NativeSettingsAITests {
    @Test func modelSelectionsRetainIndependentRawPresenceAndSourceFallbacks() async throws {
        let service = SettingsAIFixtureService()
        let model = NativeSettingsAIModel(service: service)
        model.configure(appRaw: .object(["aiDefaultModel": .string("unknown-local")]))
        await model.load()
        #expect(model.selectedLocalModel == "unknown-local")
        #expect(model.selectedAnswerDepth == "product-default")
        model.configure(
            appRaw: .object(["aiDefaultModel": .string(""), "aiAnswerDepth": .string("detailed")]))
        #expect(model.selectedLocalModel == "")
        #expect(model.selectedAnswerDepth == "detailed")
        model.didDisappear()
    }
    /// A23-5: closing the section saves a valid new benchmark that is still in the field.
    @Test func closingTheSectionSavesTheTypedBenchmark() async {
        let model = NativeSettingsAIModel(service: SettingsAIFixtureService())
        model.configure(appRaw: .object(["analysisBenchmark": .string("ACWI")]))
        var saved: [TaxValue?] = []
        await model.load()
        model.didDisappear { saved.append($0) }
        #expect(saved.isEmpty)
        await model.load()
        model.updateBenchmarkDraft("spy")
        model.didDisappear { saved.append($0) }
        #expect(saved == [.string("SPY")])
        // Not open any more: the emptied field says nothing.
        model.didDisappear { saved.append($0) }
        #expect(saved.count == 1)
        await model.load()
        model.updateBenchmarkDraft("not valid")
        model.didDisappear { saved.append($0) }
        #expect(saved.count == 1)
    }
    @Test func benchmarkBlurNormalizesOnlyValidDraftAndClearRemovesPresence() {
        let model = NativeSettingsAIModel(service: SettingsAIFixtureService())
        model.updateBenchmarkDraft(" \u{FEFF}acwi.us \u{FEFF}")
        var edit: TaxValue? = .string("old")
        model.commitBenchmark { edit = $0 }
        #expect(edit == .string("ACWI.US") && !model.benchmarkError)
        model.updateBenchmarkDraft("invalid value")
        model.commitBenchmark { edit = $0 }
        #expect(edit == .string("ACWI.US") && model.benchmarkDraft == "invalid value" && model.benchmarkError)
        model.clearBenchmark { edit = $0 }
        #expect(edit == nil && model.benchmarkDraft.isEmpty && !model.benchmarkError)
        model.updateBenchmarkDraft(String(repeating: "A", count: 40))
        #expect(model.benchmarkDraft.utf16.count == 32)
        #expect(NativeSettingsAIText.trim("\u{FEFF}x\u{FEFF}") == "x")
        #expect(NativeSettingsAIText.trim("\u{0085}") == "\u{0085}")
    }
    @Test func freshReceiptsSkipSharedReadsAndOnlyNewerSeedsReplace() async throws {
        let service = SettingsAIFixtureService()
        let date = Date(timeIntervalSince1970: 100)
        let model = NativeSettingsAIModel(service: service, now: { date })
        let status = try settingsAIStatusFixture()
        let models = [try AIChatOllamaModel(raw: .object(["name": .string("local")]))]
        model.seedSharedStatus(status, fetchedAt: date)
        model.seedSharedModels(models, fetchedAt: date)
        await model.load()
        let reads = await service.counts()
        #expect(reads.status == 0 && reads.models == 0)
        model.seedSharedStatus(try settingsAIStatusFixture(ok: false), fetchedAt: date.addingTimeInterval(-1))
        #expect(model.ollamaStatus?.ok == true)
        model.seedSharedStatus(try settingsAIStatusFixture(ok: false), fetchedAt: date.addingTimeInterval(1))
        #expect(model.ollamaStatus?.ok == false)
        model.didDisappear()
    }
    @Test(.timeLimit(hangGuard(minutes: 1)))
    func newerSiblingReceiptsResolvePausedSharedQueriesWithoutAForcedReread() async throws {
        let service = SettingsAIFixtureService()
        let date = Date(timeIntervalSince1970: 100)
        let model = NativeSettingsAIModel(service: service, now: { date })
        model.isOnline = false
        model.isForeground = false
        await model.load()
        model.seedSharedStatus(try settingsAIStatusFixture(), fetchedAt: date)
        model.seedSharedModels([], fetchedAt: date)
        let providers = AsyncStream<Void>.makeStream()
        defer {
            model.didDisappear()
            providers.continuation.finish()
        }
        withObservationTracking { _ = model.providerStatuses } onChange: { providers.continuation.yield(()) }
        model.isOnline = true
        model.isForeground = true
        var providerUpdates = providers.stream.makeAsyncIterator()
        _ = await providerUpdates.next()
        let reads = await service.counts()
        #expect(reads.status == 0 && reads.models == 0)
        #expect(reads.providers == 1)
        #expect(model.providerStatuses != nil)
    }
    @Test(.timeLimit(hangGuard(minutes: 1)))
    func reconnectAndFocusCannotReplayALaneAlreadyResumedByTheReconnect() async throws {
        let service = SettingsAIFixtureService()
        let clock = SettingsAIClock(Date(timeIntervalSince1970: 100))
        let model = NativeSettingsAIModel(service: service, now: { clock.value() })
        model.isOnline = false
        await model.load()
        model.seedSharedStatus(try settingsAIStatusFixture(), fetchedAt: clock.value())
        model.seedSharedModels([], fetchedAt: clock.value())
        var starts = await service.pausePrivateStatusReads().makeAsyncIterator()
        let reconnectCompleted = AsyncStream<Void>.makeStream()
        defer {
            model.didDisappear()
            reconnectCompleted.continuation.finish()
            Task { await service.releasePrivateStatusReads() }
        }
        model.didReceiveStatus = { _ in reconnectCompleted.continuation.yield(()) }
        model.isOnline = true
        let first = try #require(await starts.next())
        #expect(first == .providers)
        model.isForeground = false
        model.isForeground = true

        // Only Ollama status expires. Its receipt follows the reconnect's entire paused-read loop,
        // so the final counts include any replay of the already resumed providers lane.
        clock.advance(16)
        await service.releasePrivateStatusRead(first)
        var completed = reconnectCompleted.stream.makeAsyncIterator()
        _ = await completed.next()
        let reads = await service.counts()
        #expect(reads.providers == 1)
        #expect(reads.status == 1 && reads.models == 0)
        #expect(model.providerStatuses != nil)
    }
    @Test func saveClearsImmediatelyOnFailureWithoutLeakingTheErrorAndDoesNotClearEnv() async throws {
        let service = SettingsAIFixtureService()
        await service.setSaveFailure(true)
        let model = NativeSettingsAIModel(service: service)
        await model.load()
        var notices: [String] = []
        model.didNotice = { notices.append($0) }
        model.setKeyInput("env", " \u{FEFF}synthetic-input\u{FEFF} ")
        let task = Task { await model.saveProviderKey("env") }
        await service.waitForWrite()
        #expect(model.keyInput("env").isEmpty)
        #expect(!model.canSaveKey("settings") && !model.canClearKey("env"))
        #expect(model.canClearKey("settings"))
        model.setKeyInput("env", "next-draft")
        await service.releaseWrite()
        await task.value
        #expect(notices == ["settings.research.saveFailed"])
        #expect(model.keyInput("env") == "next-draft")
        #expect(await service.savedInput() == "synthetic-input")
        await model.clearProviderKey("env")
        #expect(await service.clearCount() == 0)
        model.didDisappear()
    }
    @Test func offlineSubmittedMutationWaitsForFocusedReconnectAfterPaneUnmount() async throws {
        let service = SettingsAIFixtureService()
        let model = NativeSettingsAIModel(service: service)
        await model.load()
        model.isOnline = false
        model.isForeground = false
        model.setKeyInput("settings", "synthetic")
        let write = Task { await model.saveProviderKey("settings") }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !model.isSavingKey && ContinuousClock.now < deadline { await Task.yield() }
        #expect(model.isSavingKey && model.keyInput("settings").isEmpty)
        #expect(await service.savedInput() == nil)
        model.didDisappear()
        model.isOnline = true
        await Task.yield()
        #expect(await service.savedInput() == nil)
        model.isForeground = true
        await service.waitForWrite()
        await service.releaseWrite()
        await write.value
        #expect(await service.savedInput() == "synthetic")
    }
    @Test func modelsStartAfterHealthyStatusWithoutWaitingForOtherStatusQueries() async throws {
        let service = SettingsAIFixtureService()
        var starts = await service.pausePrivateStatusReads().makeAsyncIterator()
        defer { Task { await service.releasePrivateStatusReads() } }
        let model = NativeSettingsAIModel(service: service)
        let load = Task { await model.load() }
        _ = await starts.next()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while await service.counts().models == 0 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(await service.counts().models == 1)
        #expect(model.ollamaModels?.first?.name == "local")
        await service.releasePrivateStatusRead(.providers)
        await load.value
        model.didDisappear()
    }
    @Test func onlineBackgroundMountReadsButFocusAloneDoesNotRefreshExpiredQueries() async throws {
        let service = SettingsAIFixtureService()
        let clock = SettingsAIClock(Date(timeIntervalSince1970: 100))
        let model = NativeSettingsAIModel(service: service, now: { clock.value() })
        model.isForeground = false
        await model.load()
        let first = await service.counts()
        #expect(first.status == 1 && first.models == 1)
        clock.advance(200)
        model.isForeground = true
        await Task.yield()
        #expect(await service.counts() == first)
        #expect(model.statusPollInterval == 30)
        model.seedSharedStatus(try settingsAIStatusFixture(ok: false), fetchedAt: clock.value())
        #expect(model.statusPollInterval == 120)
        model.seedSharedStatus(
            try settingsAIStatusFixture(ok: false, enabled: false), fetchedAt: clock.value().addingTimeInterval(1))
        #expect(model.statusPollInterval == nil)
        model.didDisappear()
    }
    @Test func providerRetryKeepsSourceDelayAndWaitsForFocusToContinueBackgroundFailure() async throws {
        let service = SettingsAIFixtureService()
        await service.setProviderFailures(1)
        let delays = SleepRecorder()
        let model = NativeSettingsAIModel(service: service, sleep: { await delays.record($0) })
        model.isForeground = false
        await model.load()
        #expect(await service.counts().providers == 1)
        #expect(model.providerStatuses == nil)
        #expect(await delays.delays == [.seconds(1)])
        model.isForeground = true
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while model.providerStatuses == nil && ContinuousClock.now < deadline { await Task.yield() }
        #expect(model.providerStatuses?.total == 2)
        #expect(await service.counts().providers == 2)
        #expect(await delays.delays == [.seconds(1)])
        model.didDisappear()
    }
    @Test func actualReadsPublishReceiptsWithoutEchoingSeededSnapshots() async throws {
        let service = SettingsAIFixtureService()
        let model = NativeSettingsAIModel(service: service)
        var statusReads = 0
        var modelReads = 0
        model.didReceiveStatus = { _ in statusReads += 1 }
        model.didReceiveModels = { _ in modelReads += 1 }
        await model.load()
        #expect(statusReads == 1 && modelReads == 1)
        let receipt = try #require(model.sharedStatusReceipt)
        model.seedSharedStatus(receipt.value, fetchedAt: receipt.fetchedAt.addingTimeInterval(1))
        #expect(statusReads == 1)
        model.didDisappear()
    }
}

private final class SettingsAIClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date) { self.date = date }
    func value() -> Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date = date.addingTimeInterval(seconds) } }
}
private struct SettingsAIReadCounts: Equatable, Sendable {
    var status = 0, models = 0, providers = 0
}
private enum SettingsAIPrivateRead: Hashable, Sendable { case providers }
private actor SettingsAIFixtureService: NativeSettingsAIService {
    private var reads = SettingsAIReadCounts()
    private var providerFailures = 0
    private var privateReadsToPause: Set<SettingsAIPrivateRead> = []
    private var privateReadStarts: AsyncStream<SettingsAIPrivateRead>.Continuation?
    private var privateReadGates: [SettingsAIPrivateRead: CheckedContinuation<Void, Never>] = [:]
    func pausePrivateStatusReads() -> AsyncStream<SettingsAIPrivateRead> {
        let starts = AsyncStream<SettingsAIPrivateRead>.makeStream()
        privateReadStarts = starts.continuation
        privateReadsToPause = [.providers]
        return starts.stream
    }
    func releasePrivateStatusRead(_ lane: SettingsAIPrivateRead) {
        privateReadGates.removeValue(forKey: lane)?.resume()
    }
    func releasePrivateStatusReads() {
        privateReadsToPause = []
        for lane in Array(privateReadGates.keys) { releasePrivateStatusRead(lane) }
        privateReadStarts?.finish()
    }
    private func pausePrivateReadIfNeeded(_ lane: SettingsAIPrivateRead) async {
        guard privateReadsToPause.remove(lane) != nil else { return }
        await withCheckedContinuation {
            privateReadGates[lane] = $0
            privateReadStarts?.yield(lane)
        }
    }
    func setProviderFailures(_ value: Int) { providerFailures = value }
    private var saveFailure = false
    private var input: String?
    private var clears = 0
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var finish: CheckedContinuation<Void, Never>?
    func setSaveFailure(_ value: Bool) { saveFailure = value }
    func counts() -> SettingsAIReadCounts { reads }
    func savedInput() -> String? { input }
    func clearCount() -> Int { clears }
    func waitForWrite() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func releaseWrite() {
        finish?.resume()
        finish = nil
    }
    private func gatedWrite() async {
        await withCheckedContinuation { continuation in
            finish = continuation
            started = true
            for waiter in startWaiters { waiter.resume() }
            startWaiters = []
        }
    }
    func settingsAIStatus() throws -> AIChatOllamaStatus {
        reads.status += 1
        return try settingsAIStatusFixture()
    }
    func settingsAIModels() throws -> [AIChatOllamaModel] {
        reads.models += 1
        return [try .init(raw: .object(["name": .string("local")]))]
    }
    func settingsAIProviderKeys() async throws -> NativeSettingsAIProviderStatuses {
        reads.providers += 1
        await pausePrivateReadIfNeeded(.providers)
        if providerFailures > 0 {
            providerFailures -= 1
            throw APIError.network("synthetic provider status failure")
        }
        return try settingsAIProviders()
    }
    func settingsAISetProviderKey(provider: String, input: String) async throws -> NativeSettingsAIProviderStatuses {
        self.input = input
        await gatedWrite()
        if saveFailure { throw APIError.network("Do not display this synthetic response") }
        return try settingsAIProviders()
    }
    func settingsAIClearProviderKey(provider: String) { clears += 1 }
}
private func settingsAIStatusFixture(ok: Bool = true, enabled: Bool = true) throws -> AIChatOllamaStatus {
    try .init(
        raw: .object([
            "ok": .bool(ok), "enabled": .bool(enabled), "baseUrl": .string("http://fixture.invalid"),
            "defaultModel": .string("local"),
        ]))
}
private func settingsAIProviders() throws -> NativeSettingsAIProviderStatuses {
    try .init(
        raw: .object([
            "total": .number(2),
            "items": .array(
                ["settings", "env"].map { source in
                    .object([
                        "provider": .string(source), "label": .string(source), "envVar": .string("FIXTURE_KEY"),
                        "configured": .bool(true), "source": .string(source), "masked": .string("***tail"),
                    ])
                }),
        ]))
}
