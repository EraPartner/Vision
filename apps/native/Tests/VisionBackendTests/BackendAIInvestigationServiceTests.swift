import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// What the investigation screen sees of a job: it starts and resumes at once, follows the run by
/// reading the job, and always reaches a state it can stop at. The model answers only when a test
/// lets it.
@Suite(.timeLimit(.minutes(15))) struct BackendAIInvestigationServiceTests {
    /// An Ollama that takes every request and answers it, with a failure, once `answer` is called.
    private final class SilentModel: OllamaFetching {
        private struct NoAnswer: Error {}
        private let isAnswering = Mutex(false)
        private let count = Mutex(0)
        var requests: Int { count.withLock { $0 } }

        func answer() { isAnswering.withLock { $0 = true } }

        private func wait() async throws -> ProviderResponse {
            count.withLock { $0 += 1 }
            while !isAnswering.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            throw NoAnswer()
        }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse { try await wait() }
        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse { try await wait() }
        func resolve(_ host: String) throws -> [String] { ["127.0.0.1"] }
    }

    private struct Fixture {
        let model = SilentModel()
        let dependencies: InProcessBackend.AppDependencies
        let service: BackendAIInvestigationService

        init() throws {
            let file = try ParityTests.migratedDatabase(seed: [])
            dependencies = .init(
                database: BackendDatabase(path: file.path, time: ParityTests.recorderTime), fetcher: model)
            service = BackendAIInvestigationService(dependencies: dependencies)
        }

        /// The job once its run let go of it.
        func ended(_ id: AiInvestigationID) async throws -> AIInvestigation {
            while dependencies.investigations.isRunning(id: id.rawValue) {
                try await Task.sleep(for: .milliseconds(5))
            }
            return try await service.investigationGet(id: id)
        }

        /// The run of `id` waits for the model.
        func reachesTheModel(after requests: Int = 0) async throws {
            while model.requests <= requests { try await Task.sleep(for: .milliseconds(5)) }
        }
    }

    private static func request(_ question: String) -> TaxValue {
        .object([
            "question": .string(question), "depth": .string("quick"),
            "scope": everything,
        ])
    }
    private static let everything: TaxValue = .object(["workspaces": .array([.string("cross-workspace")])])

    private static let period: TaxValue = .object([
        "workspaces": .array([.string("cross-workspace")]), "dateFrom": .string("2026-01-01"),
        "dateTo": .string("2026-02-28"),
    ])

    /// The states in which the screen keeps following a job.
    private static func runs(_ state: AIInvestigationState) -> Bool { state == .queued || state == .running }

    /// Before, the screen waited for the whole run and could neither cancel nor follow it.
    @Test func aStartAnswersWhileTheRunGoesOn() async throws {
        let fixture = try Fixture()
        let started = try await fixture.service.investigationCreate(Self.request("How much do I own?"))
        #expect(Self.runs(started.state))
        try await fixture.reachesTheModel()
        #expect(try await fixture.service.investigationGet(id: started.id).state == .running)
        fixture.model.answer()
        let ended = try await fixture.ended(started.id)
        #expect(!Self.runs(ended.state))
        #expect(ended.result != nil)
    }

    @Test func aCancelStopsTheRun() async throws {
        let fixture = try Fixture()
        let started = try await fixture.service.investigationCreate(Self.request("How much do I own?"))
        try await fixture.reachesTheModel()
        #expect(try await fixture.service.investigationCancel(id: started.id).state == .cancelled)
        #expect(!fixture.dependencies.investigations.isRunning(id: started.id.rawValue))
        // A job that ended cannot be cancelled again.
        await #expect(throws: DomainError.self) { try await fixture.service.investigationCancel(id: started.id) }
    }

    /// A job that waits for an answer from the user has no run that could take the cancellation.
    @Test func aJobThatWaitsForTheUserCanBeCancelledOrAnswered() async throws {
        let fixture = try Fixture()
        let question = Self.request("Compare my spending")
        let first = try await fixture.service.investigationCreate(question)
        #expect(try await fixture.ended(first.id).state == .waiting)
        #expect(try await fixture.service.investigationCancel(id: first.id).state == .cancelled)

        let second = try await fixture.service.investigationCreate(question)
        #expect(try await fixture.ended(second.id).state == .waiting)
        let resumed = try await fixture.service.investigationResume(
            id: second.id, clarification: "The first two months", scope: Self.period)
        #expect(Self.runs(resumed.state))
        try await fixture.reachesTheModel()
        fixture.model.answer()
        #expect(try await !Self.runs(fixture.ended(second.id).state))
    }

    /// The screen follows the resumed job until it ends, so it may not still read the state in
    /// which the last run left it.
    @Test func aResumedJobIsBackInLine() async throws {
        let fixture = try Fixture()
        fixture.model.answer()
        let started = try await fixture.service.investigationCreate(Self.request("How much do I own?"))
        let ended = try await fixture.ended(started.id)
        #expect(ended.state == .partial || ended.state == .failed)
        let resumed = try await fixture.service.investigationResume(
            id: started.id, clarification: "Again", scope: Self.everything)
        #expect(Self.runs(resumed.state))
        #expect(try await !Self.runs(fixture.ended(started.id).state))
    }

    @Test func aDeleteStopsTheRun() async throws {
        let fixture = try Fixture()
        let started = try await fixture.service.investigationCreate(Self.request("How much do I own?"))
        try await fixture.reachesTheModel()
        try await fixture.service.investigationDelete(id: started.id)
        while fixture.dependencies.investigations.isRunning(id: started.id.rawValue) {
            try await Task.sleep(for: .milliseconds(5))
        }
        await #expect(throws: DomainError.self) { try await fixture.service.investigationGet(id: started.id) }
    }
}
