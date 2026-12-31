# Calling Blood from Swift

**Tried** with the loan schedule, on Linux with Swift 6.2: a static library, all 187 recorded and 3,000 other
requests right, the same from eight threads at once. **Not tried**: on a Mac, in Xcode, in the app.

## The Blood side

`examples/loan_schedule/bridge.blood`. Text in, text out, so that no type has to be kept the same on both sides.

- `@export("vision_...") pub fn`, with the name in `ffi: Ffi { symbols: ["vision_*"] }` of `package.blood`.
- The function has no `fails`. Every failure becomes an answer that Swift can tell apart: `ok`, `refused`, `broken`.
- It never cuts an answer short. It returns the length it needs, and Swift calls again.

```bash
blood build --emit staticlib --emit-header vision.h --rt-prefix vision -o libvision.a
```

`--rt-prefix` renames the functions of Blood's runtime, here to `vision_last_trap_code` and so on. The Linux library
was 1.2 MB. For a Mac add `--target` (see `blood build --help`); that needs Xcode's tools.

## The Swift side

```swift
import CVision  // a module map with vision.h

enum LoanScheduleBridge {
    struct Trapped: Error { let code: Int32, message: String }

    /// The answer of the Blood library for a request, both as JSON text.
    static func answer(_ request: String) throws(Trapped) -> String {
        let input = Array(request.utf8)
        var output = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let length = Int(vision_loan_schedule(input, input.count, &output, output.count))
            guard length > 0 else {
                throw Trapped(code: vision_last_trap_code(), message: String(cString: vision_last_trap_msg()))
            }
            if length <= output.count { return String(decoding: output[..<length], as: UTF8.self) }
            output = [UInt8](repeating: 0, count: length)
        }
    }
}
```

- **A trap** (overflow, an index out of range) does not end the app. The call returns 0 and the code is read on the same
  thread, before the next call. Tried with a forced one: the message named the file and line, and the next call worked.
- **Threads.** Calls from Swift's own threads worked without preparation. The header also has `vision_thread_enter` and
  `vision_thread_leave`, for memory that a thread leaves behind. Whether the app needs them was not measured.
- **`Trapped` is an error that the user has to see**, not a reason to fall back to the Swift version in silence.
- The native lint forbids unsafe pointers. The call above passes arrays and needs none.

## In the app

Before the first library is linked:

- the ADR of `SKILL.md`, and the pinned compiler on the Mac and in CI;
- `packaging/AGENTS.md`: the payload ships `db/` and `vision-apple-ai` only, checked by `RuntimePayload.swift`. A static
  library is part of the app's own file and adds nothing to the payload;
- the license texts of Blood's runtime and packages (`LICENSE`, `THIRD-PARTY-NOTICES.md`) with the release;
- the existing Swift parity test, run against the bridge as well, so that CI on a Mac compares the answers.
