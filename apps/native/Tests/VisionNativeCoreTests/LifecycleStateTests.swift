import Foundation
import Testing

@testable import VisionNativeCore

/// The transitions of the lifecycles that are enums instead of loose flags: the chat stream
/// snapshot and the app's quit sequence.
@Suite struct ChatStreamSnapshotTransitionTests {
    @Test func aNewSnapshotIsIdleWithoutAnError() {
        let snapshot = AIChatStreamSnapshot()
        #expect(snapshot.status == .idle)
        #expect(!snapshot.isStreaming)
        #expect(snapshot.error == nil)
    }

    @Test func beginStreamsAndClearsTheLastError() {
        var snapshot = AIChatStreamSnapshot()
        snapshot.begin()
        snapshot.end(.interrupted("network"))
        snapshot.begin()
        #expect(snapshot.status == .streaming)
        #expect(snapshot.isStreaming)
        #expect(snapshot.error == nil)
    }

    @Test(arguments: [
        (AIChatStreamEnd.stopped, AIChatStreamStatus.stopped, String?.none),
        (.interrupted("Stream ended without terminal event"), .interrupted, "Stream ended without terminal event"),
        (.timedOut("Chat stream timed out"), .timedOut, "Chat stream timed out"),
    ])
    func endSetsTheStatusWithItsError(outcome: AIChatStreamEnd, status: AIChatStreamStatus, error: String?) {
        var snapshot = AIChatStreamSnapshot()
        snapshot.begin()
        snapshot.end(outcome)
        #expect(snapshot.status == status)
        #expect(!snapshot.isStreaming)
        #expect(snapshot.error == error)
    }

    /// A terminal `error` frame that arrives after `complete` (the snapshot was cleared) still
    /// records the interruption, as before.
    @Test func endAppliesToASnapshotThatIsNotStreaming() {
        var snapshot = AIChatStreamSnapshot()
        snapshot.end(.interrupted("Late terminal error"))
        #expect(snapshot.status == .interrupted)
        #expect(snapshot.error == "Late terminal error")
        snapshot.end(.stopped)
        #expect(snapshot.status == .stopped)
        #expect(snapshot.error == nil)
    }
}

@Suite struct QuitSequenceTests {
    @Test func aRunningAppConfirmsThenBeginsOnce() {
        var quit = QuitSequence()
        #expect(quit.phase == .running)
        #expect(quit.request == .confirmAndBegin)
        let began = quit.begin()
        #expect(began)
        #expect(quit.phase == .shuttingDown)
        #expect(quit.request == .wait)
        let beganAgain = quit.begin()
        #expect(!beganAgain)
        #expect(quit.phase == .shuttingDown)
    }

    /// The shutdown and its hard timeout both finish; only the first replies to AppKit.
    @Test func finishAnswersOnlyTheFirstCaller() {
        var quit = QuitSequence()
        quit.begin()
        let finished = quit.finish()
        #expect(finished)
        #expect(quit.phase == .finished)
        #expect(quit.request == .terminateNow)
        let finishedAgain = quit.finish()
        #expect(!finishedAgain)
        let restarted = quit.begin()
        #expect(!restarted)
        #expect(quit.phase == .finished)
    }

    /// A cancelled confirmation never calls `begin()`, so the next Quit asks again.
    @Test func aCancelledConfirmationLeavesTheAppRunning() {
        let quit = QuitSequence()
        #expect(quit.request == .confirmAndBegin)
        #expect(quit.phase == .running)
    }
}
