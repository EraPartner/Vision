import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

/// The service-call log of ADR-278, at its recorder and model boundary.
@MainActor @Suite struct ServiceCallLogTests {
    private func event(
        _ id: UInt64, _ outcome: ServiceCallEvent.Outcome, service: String = "BackendAccountsService",
        operation: String = "accounts()", duration: Double? = nil
    ) -> ServiceCallEvent {
        .init(
            id: id, source: .service, service: service, operation: operation,
            startedAt: Date(timeIntervalSince1970: 0), durationMs: outcome == .inFlight ? nil : duration,
            outcome: outcome)
    }

    /// Drains what the recorder has yielded so far.
    private func drain(_ log: ServiceCallLog, count: Int) async -> [ServiceCallEvent] {
        var events: [ServiceCallEvent] = []
        for await event in log.events {
            events.append(event)
            if events.count == count { break }
        }
        return events
    }

    /// The header cue shows for a refresh of shown data, not a cold first load.
    @Test func refreshCueSkipsColdLoadsAndShowsForRepeatedOperations() {
        let model = ServiceCallLogModel()
        model.record(event(1, .inFlight))
        #expect(!model.isRefreshingShownData)
        model.record(event(1, .success, duration: 5))
        model.record(event(2, .inFlight))
        #expect(model.isRefreshingShownData)
        model.record(event(2, .success, duration: 5))
        model.record(event(3, .inFlight, operation: "createAccount(_:)"))
        #expect(!model.isRefreshingShownData)
        model.record(event(3, .failure("validation"), operation: "createAccount(_:)", duration: 2))
        model.record(event(4, .inFlight, operation: "createAccount(_:)"))
        #expect(!model.isRefreshingShownData)
    }

    @Test func aFinishedCallLeavesInFlightAndTheLogIsNewestFirstAndCapped() {
        let model = ServiceCallLogModel()
        model.record(event(1, .inFlight))
        #expect(model.inFlight.count == 1 && model.log.isEmpty)
        model.record(event(1, .success, duration: 12))
        #expect(model.inFlight.isEmpty && model.log.first?.id == 1)
        for index in 0..<250 { model.record(event(UInt64(100 + index), .success, duration: 1)) }
        #expect(model.log.count == ServiceCallLogModel.ringCapacity)
        #expect(model.log.first?.id == 349)
    }

    @Test func theFilterMatchesServiceOrOperationCaseInsensitively() {
        let model = ServiceCallLogModel()
        model.record(event(1, .success, service: "BackendTransactionsService", operation: "page(_:)", duration: 1))
        model.record(event(2, .success, service: "APIClient", operation: "listTags", duration: 1))
        model.filter = "TRANSACTIONS"
        #expect(model.visibleEvents.map(\.id) == [1])
        model.filter = "listtags"
        #expect(model.visibleEvents.map(\.id) == [2])
    }

    @Test func metricsUseNearestRankPercentiles() {
        let model = ServiceCallLogModel()
        for (index, duration) in [10.0, 20, 30, 40, 1500].enumerated() {
            model.record(event(UInt64(index), .success, duration: duration))
        }
        model.record(event(10, .failure("notFound"), duration: 5))
        model.record(event(11, .success, operation: "archive(_:)", duration: 3))
        #expect(model.totalCalls == 7)
        #expect(abs(model.errorRate - 1.0 / 7.0) < 1e-9)
        #expect(model.slowCalls.map(\.id) == [4])
        let top = model.topOperations
        #expect(top.first?.key == "BackendAccountsService.accounts()")
        #expect(top.first?.count == 6 && top.first?.errorCount == 1)
        // Nearest rank on [5, 10, 20, 30, 40, 1500]: floor(6 * 0.5) = 3 → 30; floor(6 * 0.95) = 5 → 1500.
        #expect(top.first?.p50 == 30 && top.first?.p95 == 1500)
        model.reset()
        #expect(model.totalCalls == 0 && model.log.isEmpty && !model.isRefreshingShownData)
    }

    /// `measure` yields a start and an end with one id; failures carry their kind, not the message.
    @Test func theRecorderLogsOutcomesWithoutMessages() async throws {
        let log = ServiceCallLog()
        let value = try await log.measure(.service, service: "S", operation: "ok") { () async throws -> Int in 7 }
        #expect(value == 7)
        await #expect(throws: DomainError.self) {
            try await log.measure(.service, service: "S", operation: "bad") { () async throws -> Int in
                throw DomainError.validation("IBAN BE71 0961 2345 6769 is taken")
            }
        }
        await #expect(throws: CancellationError.self) {
            try await log.measure(.service, service: "S", operation: "gone") { () async throws -> Int in
                throw CancellationError()
            }
        }
        let events = await drain(log, count: 6)
        #expect(events.map(\.outcome) == [.inFlight, .success, .inFlight, .failure("validation"), .inFlight, .cancelled])
        #expect(events[0].id == events[1].id && events[2].id == events[3].id && events[0].id != events[2].id)
        #expect(events[1].durationMs != nil && events[0].durationMs == nil)
        #expect(!String(describing: events).contains("BE71"))
    }
}
