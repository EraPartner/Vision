import Foundation
import Synchronization
import Testing

@testable import VisionNativeCore

/// The one rule about when a screen's answer is still fresh.
@Suite(.timeLimit(hangGuard(minutes: 1))) @MainActor struct ScreenReadTests {
    /// A database with one number in it. A read takes the number and then waits for its turn to answer.
    @MainActor private final class Source {
        var stored = 1
        private(set) var shown: [Int] = []
        private(set) var started = 0
        /// Reads that wait before they answer, by number.
        var gates: [Int: CallGate] = [:]
        var fails = false

        func read() async -> Bool {
            started += 1
            let value = stored
            await gates[started]?.wait()
            if fails { return false }
            shown.append(value)
            return true
        }
    }

    private final class Clock: Sendable {
        private let time = Mutex(Date(timeIntervalSince1970: 0))
        var now: Date { time.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
    }

    private let source = Source()
    private let clock = Clock()

    private func reads<Key>(_: Key.Type = OnlyAnswer.self) -> ScreenRead<Key> {
        ScreenRead(lifetime: 30, now: { [clock] in clock.now })
    }

    private func until(_ predicate: () -> Bool) async {
        while !predicate(), !Task.isCancelled { await Task.yield() }
    }

    @Test func anAnswerIsReusedForItsLifetime() async {
        let reads = reads()
        await reads.load { await source.read() }
        clock.advance(29)
        await reads.load { await source.read() }
        #expect(source.started == 1)
        clock.advance(1)
        await reads.load { await source.read() }
        #expect(source.started == 2)
        await reads.load(force: true) { await source.read() }
        #expect(source.started == 3)
        reads.expire()
        await reads.load { await source.read() }
        #expect(source.started == 4)
    }

    @Test func aSecondCallerWaitsForTheReadOnItsWay() async {
        let reads = reads()
        let gate = CallGate()
        source.gates[1] = gate
        let first = Task { await reads.load { await source.read() } }
        await until { source.started == 1 }
        let second = Task { await reads.load { await source.read() } }
        await Task.yield()
        gate.open()
        await first.value
        await second.value
        #expect(source.started == 1)
        #expect(source.shown == [1])
    }

    /// The list stayed on the old answer for its whole lifetime: it was read before the change
    /// and arrived after it.
    @Test func anAnswerReadBeforeAChangeIsNotFresh() async {
        let reads = reads()
        let gate = CallGate()
        source.gates[1] = gate
        let first = Task { await reads.load { await source.read() } }
        await until { source.started == 1 }
        source.stored = 2
        reads.expire()
        gate.open()
        await first.value
        #expect(!reads.isFresh)
        await reads.load { await source.read() }
        #expect(source.shown == [1, 2])
        #expect(reads.isFresh)
    }

    @Test func whoeverWaitsForAnOvertakenReadReadsAgain() async {
        let reads = reads()
        let gate = CallGate()
        source.gates[1] = gate
        let first = Task { await reads.load { await source.read() } }
        await until { source.started == 1 }
        source.stored = 2
        reads.expire()
        // Two callers: one more read answers both.
        let later = [
            Task { await reads.load { await source.read() } },
            Task { await reads.load(force: true) { await source.read() } },
        ]
        await Task.yield()
        gate.open()
        await first.value
        for caller in later { await caller.value }
        #expect(source.shown == [1, 2])
        #expect(source.started == 2)
    }

    @Test func aFailedReadIsNotFresh() async {
        let reads = reads()
        source.fails = true
        await reads.load { await source.read() }
        #expect(!reads.isFresh)
        source.fails = false
        await reads.load { await source.read() }
        #expect(source.started == 2)
    }

    @Test func anotherKeyDoesNotWait() async {
        let reads = reads(String.self)
        let gate = CallGate()
        source.gates[1] = gate
        let euro = Task { await reads.load("EUR") { await source.read() } }
        await until { source.started == 1 }
        await reads.load("USD") { await source.read() }
        #expect(source.shown == [1])
        #expect(reads.isFresh("USD"))
        #expect(!reads.isFresh("EUR"))
        gate.open()
        await euro.value
    }
}
