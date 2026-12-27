/// Waits until `condition` holds and answers whether it did within `limit`: for work that goes on
/// after the call that started it. The limit only ends a failing test, so it is long.
public func becomesTrue(
    within limit: Duration = .seconds(20), isolation: isolated (any Actor)? = #isolation,
    _ condition: () async throws -> Bool
) async rethrows -> Bool {
    let end = ContinuousClock.now + limit
    while true {
        if try await condition() { return true }
        guard ContinuousClock.now < end, !Task.isCancelled else { return false }
        // lint:allow test-sleep this is the wait for a condition that tests use instead of a sleep
        try? await Task.sleep(for: .milliseconds(2))
    }
}
