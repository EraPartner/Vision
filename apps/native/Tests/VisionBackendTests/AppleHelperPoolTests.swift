import Foundation
import Testing

@testable import VisionBackend

/// List-74 #58: one Apple AI helper serves the turns of a chat, each on its own.
@Suite(.serialized) struct AppleHelperPoolTests {
    /// A stand-in for `vision-apple-ai --serve` that answers with its process id and the request.
    private func helper(_ directory: URL) throws -> String {
        let script = """
            #!/bin/sh
            [ "$1" = "--serve" ] || exit 9
            while IFS= read -r line; do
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
                *fail*) echo '{"error":"busy"}'; echo '{"end":1}'; continue ;;
              esac
              echo "{\\"pid\\":$$}"
              echo "$line"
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

    private func pid(_ body: String) -> String { String(body.prefix { $0 != "\n" }) }

    @Test func turnsShareAHelperAndGetOnlyTheirOwnReply() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let first = try pool.answer(path: path, request: #"{"n":1}"#)
            let second = try pool.answer(path: path, request: #"{"n":2,"end":0}"#)
            #expect(first.code == 0 && first.body.hasSuffix("{\"n\":1}\n"))
            #expect(second.body.hasSuffix("{\"n\":2,\"end\":0}\n") && !second.body.contains("\"n\":1"))
            #expect(pid(first.body) == pid(second.body))
        }
    }

    @Test func aFailedTurnKeepsTheHelperAndACrashStartsANewOne() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let first = try pool.answer(path: path, request: "{}")
            let failed = try pool.answer(path: path, request: #"{"a":"fail"}"#)
            #expect(failed.code == 1 && failed.body == "{\"error\":\"busy\"}\n")
            #expect(pid(try pool.answer(path: path, request: "{}").body) == pid(first.body))
            // The kept helper ends on it, and so does the new one: the reply is what it said.
            let crashed = try pool.answer(path: path, request: #"{"a":"crash"}"#)
            #expect(crashed.code == 1 && crashed.body == "{\"error\":\"gone\"}\n")
            #expect(!pool.hasIdleHelper)
            #expect(pid(try pool.answer(path: path, request: "{}").body) != pid(first.body))
        }
    }

    @Test func twoTurnsAtOnceDoNotWaitForEachOther() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 60)
            let pids = try await withThrowingTaskGroup(of: String.self) { group in
                for _ in 0..<2 {
                    group.addTask { try pool.answer(path: path, request: #"{"a":"together"}"#).body }
                }
                var pids: Set<String> = []
                for try await body in group { pids.insert(pid(body)) }
                return pids
            }
            #expect(pids.count == 2)
            #expect(pool.hasIdleHelper)
        }
    }

    @Test func anIdleHelperEnds() async throws {
        try await withHelper { path in
            let pool = AppleHelperPool(idleFor: 0.2)
            _ = try pool.answer(path: path, request: "{}")
            #expect(pool.hasIdleHelper)
            for _ in 0..<6000 where pool.hasIdleHelper { try await Task.sleep(for: .milliseconds(50)) }
            #expect(!pool.hasIdleHelper)
        }
    }
}
