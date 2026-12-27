import Foundation
import Testing

@testable import VisionNativeCore

@Suite("The one error the screens hold")
struct DomainErrorTests {
    private struct Silent: Error {}
    private struct Spoken: LocalizedError {
        var errorDescription: String? { "The disk is full" }
    }

    @Test(arguments: [
        DomainError.validation("Name is required"), .notFound("Name is required"), .conflict("Name is required"),
        .unavailable("Name is required"),
    ])
    func aRefusalSaysItsOwnText(_ error: DomainError) {
        #expect(error.localizedDescription == "Name is required")
    }

    @Test func aDefectKeepsItsDiagnosticOutOfTheInterface() {
        let error = DomainError.internal("year: 2024 answered for 2025")
        #expect(error.localizedDescription == DomainError.internalText)
        #expect(error.message == "year: 2024 answered for 2025")
    }

    @Test func aDefectReachesTheLogUnderTheFileThatFoundIt() {
        let log = RecordingLog()
        DiagnosticLog.shared.connect(to: log)
        defer { DiagnosticLog.shared.connect(to: NullRuntimeLog()) }
        let error = DomainError.defect("rows: 3 answered for 4")
        #expect(error == .internal("rows: 3 answered for 4"))
        #expect(log.lines.contains { $0.contains("DomainErrorTests.swift") && $0.contains("rows: 3 answered for 4") })
    }

    @Test func wrappingKeepsWhatTheErrorSays() {
        #expect(DomainError.wrapping(DomainError.conflict("Changed")) == .conflict("Changed"))
        #expect(DomainError.wrapping(Spoken()) == .unavailable("The disk is full"))
        // An error without a text would read "The operation couldn't be completed".
        #expect(DomainError.wrapping(Silent()).localizedDescription == DomainError.internalText)
    }
}
