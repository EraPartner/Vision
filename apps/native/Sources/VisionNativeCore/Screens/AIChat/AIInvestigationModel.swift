public import Foundation
import Observation

/// Local-only investigations (ADR-229): the route is fixed to the configured Ollama endpoint, so there is
/// no cloud model, disclosure preview, grant or record state.
@MainActor @Observable public final class AIInvestigationModel: Sendable {
    public var question = ""
    public var depthOverride: AIInvestigationDepth?
    public var researchMode: AIResearchMode = .localOnly
    public var publicWebQuery = ""
    public var publicSymbols = ""
    public var dateFrom = ""
    public var dateTo = ""
    public var clarification = ""
    public private(set) var job: AIInvestigation?
    public private(set) var documents: [AIResearchDocument] = []
    public private(set) var busy = false
    public private(set) var error: String?
    /// The investigation that ran is done, or waits for an answer.
    @ObservationIgnored public var didEnd: (@MainActor () -> Void)?
    public var pickDocument: (@MainActor () async throws -> AIResearchDocumentFile?)?
    @ObservationIgnored private let service: any AIInvestigationService
    @ObservationIgnored private let pollDelay: Duration
    @ObservationIgnored private var settings = NativeAppSettings.defaults
    @ObservationIgnored private var active = false
    @ObservationIgnored private var visit = UUID()
    @ObservationIgnored private var jobRevision = UUID()
    @ObservationIgnored private var documentRevision = UUID()
    @ObservationIgnored private var busyCount = 0
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// The unfinished job of the last visit: it went on without the screen.
    @ObservationIgnored private var leftJob: AiInvestigationID?

    public init(service: any AIInvestigationService, pollDelay: Duration = .milliseconds(1200)) {
        self.service = service
        self.pollDelay = pollDelay
    }
    public var depth: AIInvestigationDepth {
        depthOverride ?? (AIInvestigationDepth.allCases.contains(settings.aiAnswerDepth) ? settings.aiAnswerDepth : .quick)
    }
    public var resolvedCurrency: CurrencyCode {
        ReportingFallbackCurrency.resolve(settings.defaultCurrency)
    }
    public var resolvedBenchmark: String? {
        guard let raw = settings.analysisBenchmark else { return nil }
        let value = NativeSettingsAIText.trim(raw).uppercased()
        return value.range(of: #"^[A-Z0-9][A-Z0-9._:-]{0,31}$"#, options: .regularExpression) != nil
            ? value : nil
    }
    public var language: AIInvestigationLanguage {
        settings.language == .nl ? .nl : .en
    }
    /// The model of the settings, as the chat uses it; nil leaves the choice to the backend.
    public var selectedModel: String? {
        settings.aiDefaultModel.map(NativeSettingsAIText.trim).flatMap { $0.isEmpty ? nil : $0 }
    }
    /// The job is being worked on: its state is followed, and another one cannot start beside it.
    public var isInvestigating: Bool { job.map { [.queued, .running].contains($0.state) } ?? false }
    public var runDisabled: Bool {
        busy || isInvestigating || NativeSettingsAIText.trim(question).isEmpty
            || (researchMode == .publicWeb && NativeSettingsAIText.trim(publicWebQuery).isEmpty)
            || (researchMode == .publicProviders && NativeSettingsAIText.trim(publicSymbols).isEmpty)
    }
    public var canClarify: Bool { !NativeSettingsAIText.trim(clarification).isEmpty }
    public var canCancel: Bool {
        job.map { ![.completed, .failed, .cancelled, .partial].contains($0.state) } ?? false
    }
    public var settingsSummary: [String] {
        [
            "aiResearch.localModel",
            depth == .quick ? "aiResearch.quick" : "aiResearch.detailed",
            researchMode == .localOnly
                ? "aiResearch.localOnly"
                : researchMode == .publicWeb ? "aiResearch.publicWeb" : "aiResearch.publicProviders",
        ]
    }
    /// A question, or the answer to a question back, that was typed and not sent.
    public var hasUnsentQuestion: Bool {
        guard let job else { return !busy && !NativeSettingsAIText.trim(question).isEmpty }
        return job.state == .waiting && !NativeSettingsAIText.trim(clarification).isEmpty
    }
    public func discardQuestion() {
        question = ""
        clarification = ""
    }
    public func configure(settings: NativeAppSettings) {
        self.settings = settings
    }
    public func load() async {
        if active {
            if let loadTask { await loadTask.value }
            return
        }
        active = true
        visit = UUID()
        let scope = visit
        let documentsScope = documentRevision
        let task = Task { [weak self] in
            guard let self, active, visit == scope, !Task.isCancelled else { return }
            let newDocuments = await readDocuments(visit: scope)
            guard active, visit == scope else { return }
            if let newDocuments, documentRevision == documentsScope { documents = newDocuments }
            await returnToLeftJob(visit: scope)
        }
        loadTask = task
        await task.value
        if active, visit == scope { loadTask = nil }
    }
    private func readDocuments(visit scope: UUID) async -> [AIResearchDocument]? {
        guard active, visit == scope, !Task.isCancelled else { return nil }
        return try? await service.investigationDocuments()
    }
    private func returnToLeftJob(visit scope: UUID) async {
        guard let id = leftJob else { return }
        leftJob = nil
        do {
            let value = try await service.investigationGet(id: id)
            guard active, visit == scope, job == nil else { return }
            if question.isEmpty { question = value.question }
            setJob(value)
        } catch {
            // The visit ended first, or a restored backup has no such job.
            if !active || visit != scope { leftJob = id }
        }
    }
    public func didDisappear() {
        if active { leftJob = canCancel ? job?.id : leftJob }
        active = false
        visit = UUID()
        jobRevision = UUID()
        documentRevision = UUID()
        pollTask?.cancel()
        pollTask = nil
        loadTask?.cancel()
        loadTask = nil
        question = ""
        depthOverride = nil
        researchMode = .localOnly
        publicWebQuery = ""
        publicSymbols = ""
        dateFrom = ""
        dateTo = ""
        clarification = ""
        job = nil
        documents = []
        busyCount = 0
        busy = false
        error = nil
    }
    /// Identical source scope fields; the route is always the local Ollama endpoint.
    public func input() -> TaxValue {
        .object([
            "question": .string(NativeSettingsAIText.trim(question)), "route": .string(AIInvestigationRoute.local.rawValue),
            "researchMode": .string(researchMode.rawValue),
            "publicWebQuery": optional(researchMode == .publicWeb ? NativeSettingsAIText.trim(publicWebQuery) : nil),
            "publicSymbols": .array(
                researchMode == .publicProviders
                    ? publicSymbols.split(separator: ",", omittingEmptySubsequences: false).map {
                        NativeSettingsAIText.trim(String($0)).uppercased()
                    }.filter { !$0.isEmpty }.prefix(3).map { .string($0) } : []),
            "publicMacroQueries": .array([]), "clarification": .null, "model": optional(selectedModel),
            "depth": .string(depth.rawValue), "language": .string(language.rawValue), "scope": scope(),
            "savedAnalysisId": .null,
        ])
    }
    public func scope() -> TaxValue {
        .object([
            "workspaces": .array([.string(OpenAPI.AiInvestigationRequest.Scope.WorkspacesItem.crossWorkspace.rawValue)]),
            "accountIds": .array([]),
            "investmentIds": .array([]),
            "dateFrom": optional(dateFrom.isEmpty ? nil : dateFrom),
            "dateTo": optional(dateTo.isEmpty ? nil : dateTo),
            "currency": .string(resolvedCurrency.rawValue),
            "constraints": .array(resolvedBenchmark.map { [.string("benchmark:" + $0)] } ?? []),
        ])
    }
    public func run() async {
        guard active, !runDisabled else { return }
        let scope = visit
        let request = input()
        beginBusy()
        error = nil
        defer { endBusy(visit: scope) }
        do {
            let result = try await service.investigationCreate(request)
            guard active, visit == scope else { return }
            setJob(result)
        } catch { if active, visit == scope { self.error = error.localizedDescription } }
    }
    public func uploadPickedDocument() async {
        guard active, !busy else { return }
        let scope = visit
        do {
            guard let pickDocument, let file = try await pickDocument(), active, visit == scope else {
                return
            }
            await uploadDocument(file)
        } catch { if active, visit == scope { self.error = error.localizedDescription } }
    }
    public func uploadDocument(_ file: AIResearchDocumentFile) async {
        guard active, !busy else { return }
        let scope = visit
        beginBusy()
        documentRevision = UUID()
        defer { endBusy(visit: scope) }
        do {
            let document = try await service.investigationUpload(file)
            guard active, visit == scope else { return }
            documents.insert(document, at: 0)
        } catch { if active, visit == scope { self.error = error.localizedDescription } }
    }
    public func deleteDocumentConfirmed(_ id: ResearchDocumentID) async {
        guard active else { return }
        let scope = visit
        documentRevision = UUID()
        do {
            try await service.investigationDeleteDocument(id: id)
            if active, visit == scope { documents.removeAll { $0.id == id } }
        } catch { if active, visit == scope { self.error = error.localizedDescription } }
    }
    /// A running job ends when its run notices the request, which the poll reads. One that waits for
    /// an answer has no poll and has ended here (A13-6).
    public func cancel() async {
        guard active, let job, canCancel else { return }
        let scope = visit
        do {
            let cancelled = try await service.investigationCancel(id: job.id)
            guard active, visit == scope, self.job?.id == job.id, self.job?.state == .waiting else { return }
            setJob(cancelled)
        } catch {
            if active, visit == scope { self.error = error.localizedDescription }
        }
    }
    public func resume(clarification supplied: String? = nil) async {
        guard active, let job else { return }
        let text = supplied ?? (job.state == .waiting ? NativeSettingsAIText.trim(clarification) : "Refresh local evidence")
        guard !text.isEmpty else { return }
        let scope = visit
        let id = job.id
        let revision = UUID()
        jobRevision = revision
        pollTask?.cancel()
        pollTask = nil
        do {
            let response = try await service.investigationResume(
                id: id, clarification: text, scope: self.scope())
            guard active, visit == scope, jobRevision == revision, self.job?.id == id else { return }
            setJob(response)
        } catch {
            if active, visit == scope, jobRevision == revision, self.job?.id == id {
                self.error = error.localizedDescription
                startPolling()
            }
        }
    }
    public func deleteJob() async {
        guard active, let job else { return }
        let scope = visit
        let revision = UUID()
        jobRevision = revision
        pollTask?.cancel()
        pollTask = nil
        beginBusy()
        error = nil
        defer { endBusy(visit: scope) }
        do {
            try await service.investigationDelete(id: job.id)
            if active, visit == scope, jobRevision == revision, self.job?.id == job.id { self.job = nil }
        } catch {
            if active, visit == scope, jobRevision == revision, self.job?.id == job.id {
                self.error = error.localizedDescription
                startPolling()
            }
        }
    }
    private func setJob(_ value: AIInvestigation) {
        jobRevision = UUID()
        job = value
        startPolling()
    }
    /// The states in which nothing changes until the user acts.
    private static let settled: [AIInvestigationState] = [.completed, .failed, .cancelled, .partial, .waiting]
    private func startPolling() {
        pollTask?.cancel()
        pollTask = nil
        guard active, let job, !Self.settled.contains(job.state) else { return }
        let scope = visit
        let revision = jobRevision
        let id = job.id
        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: pollDelay) } catch { return }
                guard active, visit == scope, jobRevision == revision, self.job?.id == id else { return }
                EventTask.start { [weak self] in await self?.pollJob(visit: scope, revision: revision, id: id) }
            }
        }
    }
    private func pollJob(visit scope: UUID, revision: UUID, id: AiInvestigationID) async {
        guard active, visit == scope, jobRevision == revision, job?.id == id, !Task.isCancelled else { return }
        do {
            let value = try await service.investigationGet(id: id)
            guard active, visit == scope, jobRevision == revision, job?.id == id, !Task.isCancelled else { return }
            // React's job dependency restarts its interval on each published snapshot.
            // Prior interval reads lose authority; a slow read does not postpone the next tick.
            setJob(value)
            if Self.settled.contains(value.state) { didEnd?() }
        } catch {
            // Source polling failures are silent; independent interval ticks continue.
        }
    }
    private func beginBusy() {
        busyCount += 1
        busy = true
    }
    private func endBusy(visit scope: UUID) {
        guard visit == scope else { return }
        busyCount = max(0, busyCount - 1)
        busy = busyCount > 0
    }
    private func optional(_ value: String?) -> TaxValue { value.map { .string($0) } ?? .null }
}
