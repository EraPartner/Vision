import Foundation
import Synchronization

/// Keeps one `vision-apple-ai` helper between chat turns (list-74 #58), so a turn does not start
/// a process and load the model framework again. The helper answers one request at a time and
/// gives every request a model session of its own: a chat never sees another chat's text.
///
/// A second turn at the same time gets its own helper, as every turn did before; when both are
/// done one stays. The kept helper ends after `idleFor` without a turn, and with the app, because
/// its input closes.
final class AppleHelperPool: Sendable {
    static let shared = AppleHelperPool(idleFor: 120)

    private struct Idle {
        var helper: AppleHelper?
        /// Counts the turns, so an old expiry leaves a helper that was used since.
        var turns = 0
    }

    private let idleFor: TimeInterval
    private let idle = Mutex(Idle())

    init(idleFor: TimeInterval) { self.idleFor = idleFor }

    /// One turn: the reply lines and the exit code a helper started for this turn would give.
    func answer(path: String, request: String) throws -> (code: Int, body: String) {
        let kept = idle.withLock { state in
            state.turns += 1
            defer { state.helper = nil }
            return state.helper
        }
        if let kept {
            // A helper that ended while it was idle has said nothing: ask a new one.
            if kept.path == path, let reply = kept.answer(request) {
                keep(kept)
                return reply
            }
            kept.stop()
        }
        let helper = try AppleHelper(path: path)
        guard let reply = helper.answer(request) else {
            helper.stop()
            return (1, helper.unfinishedReply)
        }
        keep(helper)
        return reply
    }

    var hasIdleHelper: Bool { idle.withLock { $0.helper?.isRunning == true } }

    private func keep(_ helper: AppleHelper) {
        let turn: Int? = idle.withLock { state in
            guard state.helper == nil else { return nil }
            state.helper = helper
            return state.turns
        }
        guard let turn else {
            helper.stop()
            return
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + idleFor) { [self] in
            let expired = idle.withLock { state -> AppleHelper? in
                guard state.turns == turn, state.helper === helper else { return nil }
                defer { state.helper = nil }
                return state.helper
            }
            expired?.stop()
        }
    }
}

/// One running helper in `--serve` mode. The pool hands it to one turn at a time.
final class AppleHelper: Sendable {
    let path: String
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    /// What a turn read before the helper ended without finishing it.
    private let unfinished = Mutex("")

    init(path: String) throws {
        self.path = path
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--serve"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = nil
        #if canImport(Darwin)
        // Writing to a helper that has ended must fail, not end the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        try process.run()
    }

    var isRunning: Bool { process.isRunning }
    var unfinishedReply: String { unfinished.withLock { $0 } }

    /// Sends the request and reads its reply up to the `{"end":code}` line. Nil when the helper
    /// ended first.
    func answer(_ request: String) -> (code: Int, body: String)? {
        guard process.isRunning, (try? input.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))) != nil
        else { return nil }
        var buffer = Data()
        var reply = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else {
                unfinished.withLock { $0 = String(decoding: reply + buffer, as: UTF8.self) }
                return nil
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex...newline]
                if let code = Self.endCode(line) { return (code, String(decoding: reply, as: UTF8.self)) }
                reply.append(line)
                buffer.removeSubrange(buffer.startIndex...newline)
            }
        }
    }

    /// The code of an end line; nil for a line of the reply.
    private static func endCode(_ line: Data) -> Int? {
        guard line.count < 32, let object = WireValue.parse(line)?.objectValue, object.entries.count == 1,
            case .number(let code)? = object["end"]
        else { return nil }
        return Int(code)
    }

    /// Closes the input, which ends the helper, and makes sure that it ends.
    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}
