/// Reads until `isReady` holds, at most twenty seconds, and answers the last value: for work that
/// goes on after the call that started it.
func polled<Value: Sendable>(
    _ read: () async throws -> Value, until isReady: (Value) -> Bool
) async throws -> Value {
    var value = try await read()
    for _ in 0..<800 where !isReady(value) {
        // lint:allow test-sleep this is the wait for a condition that tests use instead of a sleep
        try await Task.sleep(for: .milliseconds(25))
        value = try await read()
    }
    return value
}
