import Foundation
import JavaScriptCore

/// JavaScript's `JSON.parse`, for the admin data editor's `filters` parameter
/// (`services/dbEditor.ts`). The TypeScript backend runs on Bun, whose engine is
/// JavaScriptCore, so a malformed parameter fails with the same `JSON Parse error: …`
/// message as the route reports to the client; a valid one parses to the same value.
///
/// One context serves every call, under the same lock pattern as `JavaScriptRegExp`.
// lint:allow unchecked-sendable every access to the engine holds the lock
final class JavaScriptJSON: @unchecked Sendable {
    static let shared = JavaScriptJSON()

    private final class Engine {
        let context: JSContext
        let parse: JavaScriptCore.JSValue

        init() {
            // lint:allow force-unwrap JSContext() returns nil only when JavaScriptCore itself is unusable
            context = JSContext()!
            context.evaluateScript(Self.source)
            parse = context.objectForKeyedSubscript("visionJsonParse")
        }

        static let source = #"""
            function visionJsonParse(text) {
              try { return { ok: true, text: JSON.stringify(JSON.parse(text)) }; }
              catch (err) {
                return { ok: false, error: err instanceof Error ? err.message : String(err) };
              }
            }
            """#
    }

    private let lock = NSLock()
    private var engine: Engine?

    private func withEngine<T>(_ body: (Engine) -> T) -> T {
        lock.withLock {
            let current = engine ?? Engine()
            engine = current
            return body(current)
        }
    }

    /// The engine's `SyntaxError` message.
    struct ParseFailure: Error, Equatable {
        let message: String
    }

    /// `JSON.parse(text)`: the parsed value, or the engine's error message.
    func parse(_ text: String) -> Result<JSValue?, ParseFailure> {
        withEngine { engine in
            guard
                let answer = engine.parse.call(withArguments: [text]),
                let ok = answer.objectForKeyedSubscript("ok")?.toBool()
            else {
                return .success(JSValue.parse(text))
            }
            if ok {
                let value = answer.objectForKeyedSubscript("text")?.toString()
                return .success(value.flatMap(JSValue.parse))
            }
            let message = answer.objectForKeyedSubscript("error")?.toString() ?? "JSON Parse error"
            return .failure(ParseFailure(message: message))
        }
    }
}
