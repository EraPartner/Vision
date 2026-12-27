import Foundation
import Synchronization

/// Keeps `vision-apple-ai` helpers between chat turns (list-74 #58, ADR-291), so a turn does not
/// start a process and load the model framework again.
///
/// Every chat has a helper of its own, which keeps the chat's one model session. A helper never
/// gets a request of another chat, so no text can pass from one chat to another. Requests without
/// a chat share a helper that makes a new session for each.
///
/// A second turn at the same time gets its own helper; when both are done one stays. A helper ends
/// after `idleFor` without a turn, when `maxIdle` others were used since, when its chat is
/// deleted, and with the app, because its input closes.
final class AppleHelperPool: Sendable {
    static let shared = AppleHelperPool(idleFor: 600)

    private struct Kept {
        let helper: AppleHelper
        /// What the helper's session has read; nil without a chat.
        let memory: AppleChatMemory?
        /// Rises with every turn, so an old expiry leaves a helper that was used since.
        let turn: Int
    }

    private struct Idle {
        /// By chat; the nil key is the helper of the requests without one.
        var helpers: [String?: Kept] = [:]
        var turns = 0
        /// Deleted chats, so a turn that still runs does not keep its helper.
        var forgotten: Set<String> = []
    }

    private let idleFor: TimeInterval
    private let maxIdle: Int
    private let idle = Mutex(Idle())

    init(idleFor: TimeInterval, maxIdle: Int = 3) {
        self.idleFor = idleFor
        self.maxIdle = maxIdle
    }

    /// The code and the lines of a helper's whole reply.
    typealias Reply = (code: Int, body: String)

    /// What a turn passes on while the helper still writes.
    enum ReplyPart: Sendable, Equatable {
        /// A line of the reply. An error line is not passed on: a kept session that fails is
        /// replaced, and a turn that fails ends with its code.
        case line(String)
        /// The kept session failed after its first lines. A new session answers from the start, so
        /// what was passed on before does not count.
        case restart
    }

    /// `answer` that ends with its task and after `timeoutMs`, like a request to Ollama: the helper
    /// is ended, which ends the wait for its reply (A13-26). `onPart` gets each line as the helper
    /// writes it. Waiting for the helper blocks a thread, so it has one outside Swift's shared pool.
    func stoppableAnswer(
        path: String, chat: String?, body: WireObject, timeoutMs: Int,
        onPart: (ReplyPart) async throws -> Void = { _ in }
    ) async throws -> Reply {
        let turn = Turn()
        let limit = DispatchWorkItem {
            turn.stop(OllamaError("The Apple model did not answer in time", code: "TIMEOUT"))
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(timeoutMs), execute: limit)
        defer { limit.cancel() }
        let (parts, continuation) = AsyncThrowingStream<ReplyPart, any Error>.makeStream()
        let finished = Mutex<Reply?>(nil)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do {
                let reply = try answer(path: path, chat: chat, body: body, turn: turn) { continuation.yield($0) }
                finished.withLock { $0 = reply }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        return try await withTaskCancellationHandler {
            do {
                for try await part in parts { try await onPart(part) }
            } catch {
                turn.stop(error)
                throw error
            }
            // Without a reply the stream ended because the task was cancelled.
            guard let reply = finished.withLock({ $0 }) else { throw CancellationError() }
            return reply
        } onCancel: {
            turn.stop(CancellationError())
        }
    }

    /// The helper that one turn waits for, so that another thread can end the wait.
    final class Turn: Sendable {
        private struct State {
            var helper: AppleHelper?
            var stopped: (any Error)?
        }

        private let state = Mutex(State())

        func stop(_ reason: any Error) {
            let helper = state.withLock { state in
                if state.stopped == nil { state.stopped = reason }
                return state.helper
            }
            helper?.stop()
        }

        /// The helper's reply; throws when the turn is stopped before or during it.
        fileprivate func answer(
            _ helper: AppleHelper, _ request: String, onLine: (Data) -> Void
        ) throws -> Reply? {
            let stopped = state.withLock { state in
                state.helper = helper
                return state.stopped
            }
            let reply = stopped == nil ? helper.answer(request, onLine: onLine) : nil
            if let reason = state.withLock({ state in
                state.helper = nil
                return state.stopped
            }) {
                helper.stop()
                throw reason
            }
            return reply
        }
    }

    /// One turn: the reply lines and the exit code a helper started for this turn would give.
    /// A session that cannot continue, or fails to, is replaced by one that reads the request's
    /// own messages. `onPart` gets each line as the helper writes it.
    func answer(
        path: String, chat: String?, body: WireObject, turn: Turn = Turn(), onPart: (ReplyPart) -> Void = { _ in }
    ) throws -> Reply {
        var passedOn = false
        func ask(_ helper: AppleHelper, _ request: String) throws -> Reply? {
            if passedOn { onPart(.restart) }
            passedOn = false
            return try turn.answer(helper, request) { line in
                guard WireValue.parse(line)?.objectValue?["error"] == nil else { return }
                passedOn = true
                onPart(.line(String(decoding: line, as: UTF8.self)))
            }
        }
        var helper: AppleHelper?
        if let kept = idle.withLock({ $0.helpers.removeValue(forKey: chat) }) {
            if kept.helper.path == path {
                helper = kept.helper
                if let next = kept.memory?.next(body), let reply = try ask(kept.helper, next.request.jsonText),
                    reply.code == 0
                {
                    keep(kept.helper, chat: chat, memory: next.memory, reply: reply)
                    return reply
                }
            } else {
                kept.helper.stop()
            }
        }
        let start = chat == nil ? nil : AppleChatMemory.start(body)
        let request = (start?.request ?? AppleFoundationModel.fit(body)).jsonText
        if let helper {
            // A helper that ended while it was idle has said nothing: ask a new one.
            if let reply = try ask(helper, request) {
                keep(helper, chat: chat, memory: start?.memory, reply: reply)
                return reply
            }
            helper.stop()
        }
        let new = try AppleHelper(path: path)
        guard let reply = try ask(new, request) else {
            new.stop()
            return (1, new.unfinishedReply)
        }
        keep(new, chat: chat, memory: start?.memory, reply: reply)
        return reply
    }

    /// Ends the helper of a deleted chat, and with it everything the model has read of the chat.
    func forget(chat: String) {
        let kept = idle.withLock { state in
            state.forgotten.insert(chat)
            return state.helpers.removeValue(forKey: chat)
        }
        kept?.helper.stop()
    }

    func hasIdleHelper(chat: String? = nil) -> Bool {
        idle.withLock { $0.helpers[chat]?.helper.isRunning == true }
    }

    private func keep(
        _ helper: AppleHelper, chat: String?, memory: AppleChatMemory?, reply: Reply
    ) {
        var memory = memory
        if reply.code == 0 { memory?.read(reply: reply.body) } else { memory = nil }
        let (turn, stopped): (Int, AppleHelper?) = idle.withLock { [memory] state in
            state.turns += 1
            guard state.helpers[chat] == nil, chat.map(state.forgotten.contains) != true else {
                return (state.turns, helper)
            }
            state.helpers[chat] = Kept(helper: helper, memory: memory, turn: state.turns)
            guard state.helpers.count > maxIdle, let oldest = state.helpers.min(by: { $0.value.turn < $1.value.turn })
            else { return (state.turns, nil) }
            return (state.turns, state.helpers.removeValue(forKey: oldest.key)?.helper)
        }
        stopped?.stop()
        guard stopped !== helper else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + idleFor) { [self] in
            let expired = idle.withLock { state in
                state.helpers[chat]?.turn == turn ? state.helpers.removeValue(forKey: chat) : nil
            }
            expired?.helper.stop()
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

    /// Sends the request and reads its reply up to the `{"end":code}` line, with each line before
    /// it to `onLine` as it comes. Nil when the helper ended first.
    func answer(_ request: String, onLine: (Data) -> Void) -> AppleHelperPool.Reply? {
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
                onLine(line)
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
