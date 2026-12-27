import Foundation
import Testing

@testable import VisionBackend

/// List-74 #58 and ADR-291: every chat keeps an Apple AI helper with its own model session.
@Suite(.serialized) struct AppleHelperPoolTests {
    /// A stand-in for `vision-apple-ai --serve` that answers with its process id and the request.
    /// Every request is also added to a file per process: all text that one model session or its
    /// process can have seen.
    private func helper(_ directory: URL) throws -> String {
        let script = """
            #!/bin/sh
            [ "$1" = "--serve" ] || exit 9
            while IFS= read -r line; do
              echo "$line" >> "$0.seen.$$"
              case "$line" in
                *together*)
                  # Answers once two helpers are at it at the same time.
                  : > "$0.started.$$"
                  tries=0
                  while [ "$(ls "$0".started.* | wc -l)" -lt 2 ] && [ $tries -lt 3000 ]; do
                    sleep 0.1; tries=$((tries + 1))
                  done
                  ;;
                *crash*) echo '{"error":"gone"}'; exit 3 ;;
                *silent*) : > "$0.silent"; while IFS= read -r line; do :; done; exit 0 ;;
                *halfway*continue*) echo '{"message":{"content":"half"}}'; echo '{"error":"context"}'; echo '{"end":1}'; continue ;;
                *slowly*)
                  # Writes its second line once the first one was read.
                  echo '{"message":{"content":"first"}}'
                  while [ ! -e "$0.go" ]; do sleep 0.05; done
                  echo '{"message":{"content":"second"},"done":true}'; echo '{"end":0}'; continue ;;
                *refuse*continue*) echo '{"error":"context"}'; echo '{"end":1}'; continue ;;
                *lookup*)
                  echo '{"message":{"content":"","tool_calls":[{"function":{"name":"getX","arguments":{}}}]},"done":true}'
                  echo '{"end":0}'; continue ;;
                *fail*) echo '{"error":"busy"}'; echo '{"end":1}'; continue ;;
              esac
              echo "{\\"pid\\":$$}"
              echo "$line"
              echo '{"message":{"content":"answer"},"done":true}'
              echo '{"end":0}'
            done
            """
        let url = directory.appendingPathComponent("helper")
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func withHelper(_ body: (String) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(try helper(directory))
    }

    private func message(_ role: String, _ content: String, calls: Bool = false) -> WireValue {
        var object = WireObject([("role", .string(role)), ("content", .string(content))])
        if calls { object["tool_calls"] = .array([]) }
        return .object(object)
    }

    /// The request of a chat turn as the chat service sends it: every message, every time.
    private func body(_ messages: [WireValue], tool: String? = nil) -> WireObject {
        var body = WireObject([("messages", .array([message("system", "SYS")] + messages))])
        if let tool {
            body["tools"] = .array([
                .object(WireObject([("function", .object(WireObject([("name", .string(tool))])))]))
            ])
        }
        return body
    }

    /// A request with one text.
    private func ask(_ text: String) -> WireObject { body([message("user", text)]) }

    /// The request that the helper got, from its reply.
    private func request(_ reply: (code: Int, body: String)) -> WireObject {
        reply.body.split(separator: "\n").dropFirst().first.flatMap { WireValue.parse(String($0))?.objectValue }
            ?? WireObject()
    }

    private func texts(_ request: WireObject) -> [String] {
        (request["messages"]?.arrayValue ?? []).compactMap { $0.objectValue?["content"]?.stringValue }
    }

    private func pid(_ body: String) -> String { String(body.prefix { $0 != "\n" }) }

    @Test func requestsWithoutAChatShareAHelperButNoSession() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let first = try pool.answer(path: path, chat: nil, body: ask("one"))
            let second = try pool.answer(path: path, chat: nil, body: ask("two"))
            #expect(pid(first.body) == pid(second.body))
            #expect(texts(request(second)) == ["SYS", "two"])
            #expect(request(first)["session"] == nil && request(second)["session"] == nil)
        }
    }

    @Test func aChatContinuesItsSessionWithOnlyTheNewMessages() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            var chat = [message("user", "one")]
            let first = try pool.answer(path: path, chat: "a", body: body(chat, tool: "getOne"))
            #expect(request(first)["session"] == .string("new"))
            chat += [message("assistant", "answer"), message("user", "two ")]
            let second = try pool.answer(path: path, chat: "a", body: body(chat, tool: "getTwo"))
            #expect(pid(first.body) == pid(second.body))
            #expect(request(second)["session"] == .string("continue"))
            #expect(texts(request(second)) == ["two "])
            // The history limit can drop the oldest messages; the session still has them.
            chat = [message("user", "two"), message("assistant", "answer"), message("user", "three")]
            #expect(texts(request(try pool.answer(path: path, chat: "a", body: body(chat)))) == ["three"])
        }
    }

    /// Chats take turns in random order, with equal texts and equal starts, over the idle limit,
    /// with failures and with requests without a chat. No process sees text of two chats.
    @Test func noTextPassesFromOneChatToAnother() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let names = ["alpha", "bravo", "charlie", "delta", "echo"]
            var chats = names.map { _ in [message("user", "hi"), message("assistant", "answer")] }
            var random = SystemRandomNumberGenerator()
            for turn in 0..<60 {
                let index = Int.random(in: 0..<names.count, using: &random)
                let extra = ["", " refuse", " fail", " crash"][turn % 7 == 0 ? Int.random(in: 0..<4, using: &random) : 0]
                chats[index].append(message("user", "secret-\(names[index])\(extra)"))
                let reply = try pool.answer(path: path, chat: names[index], body: body(chats[index]))
                if reply.code == 0 { chats[index].append(message("assistant", "answer")) } else { chats[index].removeLast() }
                for other in names where other != names[index] { #expect(!reply.body.contains("secret-\(other)")) }
                if turn % 9 == 0 { _ = try pool.answer(path: path, chat: nil, body: ask("secret-none")) }
            }
            let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
            let seen = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("helper.seen.") }
            #expect(seen.count > names.count)
            for file in seen {
                let text = try String(contentsOf: file, encoding: .utf8)
                let owners = (names + ["none"]).filter { text.contains("secret-\($0)") }
                #expect(owners.count <= 1, "one helper read the text of \(owners)")
            }
        }
    }

    @Test func aToolResultGoesToTheSessionThatAskedForIt() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            var chat = [message("user", "lookup")]
            _ = try pool.answer(path: path, chat: "a", body: body(chat))
            chat += [message("assistant", "", calls: true), message("tool", "42")]
            let result = request(try pool.answer(path: path, chat: "a", body: body(chat)))
            #expect(result["session"] == .string("continue") && texts(result) == ["42"])
            // The stored history has the result but not the call.
            chat = [message("user", "lookup"), message("tool", "42"), message("assistant", "answer")]
            chat.append(message("user", "next"))
            #expect(texts(request(try pool.answer(path: path, chat: "a", body: body(chat)))) == ["next"])
        }
    }

    @Test func aSessionThatDoesNotFitTheRequestIsReplaced() async throws {
        try await withHelper { path in
            let start = [message("user", "one")]
            let stored = start + [message("assistant", "answer")]
            func session(after next: WireObject) throws -> (WireValue?, [String]) {
                let pool = AppleHelperPool(idleFor: 60)
                _ = try pool.answer(path: path, chat: "a", body: body(start))
                let request = request(try pool.answer(path: path, chat: "a", body: next))
                return (request["session"], texts(request))
            }
            // An answer that was stopped, so it is not in the chat.
            #expect(try session(after: body(start + [message("user", "two")])) == (.string("new"), ["SYS", "one", "two"]))
            // Another answer in the chat than the session gave.
            let other = start + [message("assistant", "other"), message("user", "two")]
            #expect(try session(after: body(other)) == (.string("new"), ["SYS", "one", "other", "two"]))
            // A question that needs a tool the session does not have.
            var tool = body(stored + [message("user", "show returns")])
            tool["tools"] = body([], tool: "getReturns")["tools"]
            #expect(try session(after: tool).0 == .string("new"))
            // The model refuses the longer session.
            let refused = try session(after: body(stored + [message("user", "refuse")]))
            #expect(refused == (.string("new"), ["SYS", "one", "answer", "refuse"]))
        }
    }

    @Test func aLongChatStartsANewSessionWithItsNewestMessages() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            var chat: [WireValue] = []
            var sessions: [WireValue?] = []
            for turn in 0..<12 {
                chat.append(message("user", "\(turn) " + String(repeating: "x", count: 1_000)))
                let request = request(try pool.answer(path: path, chat: "a", body: body(chat)))
                sessions.append(request["session"])
                #expect(texts(request).last?.hasPrefix("\(turn) ") == true)
                chat.append(message("assistant", "answer"))
            }
            #expect(sessions.first == .string("new"))
            #expect(sessions.dropFirst().contains(.string("new")) && sessions.contains(.string("continue")))
        }
    }

    @Test func aDeletedChatEndsItsHelper() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            _ = try pool.answer(path: path, chat: "a", body: ask("one"))
            _ = try pool.answer(path: path, chat: "b", body: ask("one"))
            pool.forget(chat: "a")
            #expect(!pool.hasIdleHelper(chat: "a") && pool.hasIdleHelper(chat: "b"))
            // A turn that was still running when its chat was deleted leaves nothing either.
            _ = try pool.answer(path: path, chat: "a", body: ask("one"))
            #expect(!pool.hasIdleHelper(chat: "a"))
        }
    }

    @Test func onlyTheLastUsedChatsKeepAHelper() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60, maxIdle: 2)
            for chat in ["a", "b", "a", "c"] { _ = try pool.answer(path: path, chat: chat, body: ask("one")) }
            #expect(pool.hasIdleHelper(chat: "a") && !pool.hasIdleHelper(chat: "b") && pool.hasIdleHelper(chat: "c"))
        }
    }

    @Test func aFailedTurnKeepsTheHelperAndACrashStartsANewOne() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let first = try pool.answer(path: path, chat: "a", body: ask("one"))
            let failed = try pool.answer(path: path, chat: "a", body: ask("fail"))
            #expect(failed.code == 1 && failed.body == "{\"error\":\"busy\"}\n")
            let next = try pool.answer(path: path, chat: "a", body: ask("one"))
            #expect(pid(next.body) == pid(first.body) && request(next)["session"] == .string("new"))
            // The kept helper ends on it, and so does the new one: the reply is what it said.
            let crashed = try pool.answer(path: path, chat: "a", body: ask("crash"))
            #expect(crashed.code == 1 && crashed.body == "{\"error\":\"gone\"}\n")
            #expect(!pool.hasIdleHelper(chat: "a"))
            #expect(pid(try pool.answer(path: path, chat: "a", body: ask("one")).body) != pid(first.body))
        }
    }

    @Test func twoTurnsAtOnceDoNotWaitForEachOther() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let together = ask("together")
            let pids = try await withThrowingTaskGroup(of: String.self) { group in
                for _ in 0..<2 {
                    group.addTask { try pool.answer(path: path, chat: "a", body: together).body }
                }
                var pids: Set<String> = []
                for try await body in group { pids.insert(pid(body)) }
                return pids
            }
            #expect(pids.count == 2)
            #expect(pool.hasIdleHelper(chat: "a"))
        }
    }

    @Test func anIdleHelperEnds() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 0.2)
            _ = try pool.answer(path: path, chat: "a", body: ask("one"))
            #expect(pool.hasIdleHelper(chat: "a"))
            for _ in 0..<6000 where pool.hasIdleHelper(chat: "a") { try await Task.sleep(for: .milliseconds(50)) }
            #expect(!pool.hasIdleHelper(chat: "a"))
        }
    }

    /// The first line of an answer arrives while the helper still writes the rest.
    @Test(.timeLimit(hangGuard(minutes: 2))) func linesArriveWhileTheHelperWrites() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            var lines: [String] = []
            let reply = try await pool.stoppableAnswer(path: path, chat: "a", body: ask("slowly"), timeoutMs: 600_000) {
                guard case .line(let line) = $0 else { return }
                // The helper waits for this file, so it cannot have finished before the first line.
                if lines.isEmpty { try Data().write(to: URL(fileURLWithPath: path + ".go")) }
                lines.append(line)
            }
            #expect(lines == ["{\"message\":{\"content\":\"first\"}}\n", "{\"message\":{\"content\":\"second\"},\"done\":true}\n"])
            #expect(reply.code == 0 && reply.body == lines.joined())
        }
    }

    /// A kept session that fails after its first words is replaced, and the reader is told so.
    @Test func aSessionThatFailsHalfwayStartsTheAnswerAgain() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            _ = try pool.answer(path: path, chat: "a", body: ask("one"))
            let chat = [message("user", "one"), message("assistant", "answer"), message("user", "halfway")]
            var parts: [AppleHelperPool.ReplyPart] = []
            let reply = try await pool.stoppableAnswer(path: path, chat: "a", body: body(chat), timeoutMs: 600_000) {
                parts.append($0)
            }
            #expect(parts.first == .line("{\"message\":{\"content\":\"half\"}}\n"))
            #expect(parts.dropFirst().first == .restart)
            let rest = parts.dropFirst(2).map { part in if case .line(let line) = part { line } else { "" } }
            #expect(reply.code == 0 && rest.joined() == reply.body)
        }
    }

    /// Failures are not lines of an answer, and a reader that gives up ends the helper.
    @Test(.timeLimit(hangGuard(minutes: 2))) func errorLinesStayBackAndAFailedReaderEndsTheHelper() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            var parts: [AppleHelperPool.ReplyPart] = []
            let failed = try await pool.stoppableAnswer(path: path, chat: "a", body: ask("fail"), timeoutMs: 600_000) {
                parts.append($0)
            }
            #expect(failed.code == 1 && parts.isEmpty)
            struct GivenUp: Error {}
            await #expect(throws: GivenUp.self) {
                try await pool.stoppableAnswer(path: path, chat: "b", body: ask("slowly"), timeoutMs: 600_000) { _ in
                    throw GivenUp()
                }
            }
            #expect(!pool.hasIdleHelper(chat: "b"))
        }
    }

    /// Stop ends the wait for a model that does not answer, and the chat goes on (A13-26).
    @Test(.timeLimit(hangGuard(minutes: 2))) func stopAndTheTimeLimitEndAnAnswer() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let silent = ask("silent")
            let turn = Task { try await pool.stoppableAnswer(path: path, chat: "a", body: silent, timeoutMs: 600_000) }
            while !FileManager.default.fileExists(atPath: path + ".silent") { await Task.yield() }
            turn.cancel()
            await #expect(throws: CancellationError.self) { try await turn.value }
            #expect(!pool.hasIdleHelper(chat: "a"))
            let next = try await pool.stoppableAnswer(path: path, chat: "a", body: ask("hello"), timeoutMs: 600_000)
            #expect(next.code == 0 && next.body.contains("answer"))
            await #expect(throws: OllamaError.self) {
                try await pool.stoppableAnswer(path: path, chat: "b", body: silent, timeoutMs: 100)
            }
        }
    }
}
