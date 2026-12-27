/// Waits until `condition` holds and answers whether it did: for work that goes on after the call
/// that started it. It ends after as many looks as fit in `limit`, not when the clock passes it: on a
/// busy machine this wait and the work it waits for are held up together, so the limit grows with them.
public func becomesTrue(
    within limit: Duration = .seconds(20), isolation: isolated (any Actor)? = #isolation,
    _ condition: () async throws -> Bool
) async rethrows -> Bool {
    let pause = Duration.milliseconds(5)
    for _ in 0..<Int(limit / pause) {
        if try await condition() { return true }
        if Task.isCancelled { return false }
        // lint:allow test-sleep this is the wait for a condition that tests use instead of a sleep
        try? await Task.sleep(for: pause)
    }
    return try await condition()
}
