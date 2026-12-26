import Foundation

/// The simulations of one forecast request. They need no database, so `run` works them out
/// between two reads and other reads go on meanwhile. The request reads its inputs again after a
/// simulation and takes the finished result only under the same key. A key holds every input, so
/// a write in between leads to a new simulation, never to an old answer.
struct ForecastSimulations: Sendable {
    /// Stops the read that needs a simulation.
    private struct Needed: Error {
        let key: String
        let simulate: @Sendable () throws -> any Sendable
    }

    /// The finished results by key, or nil when the simulations run inside the read.
    private var finished: [String: any Sendable]?

    /// Simulates inside the read, for a caller that already holds the session.
    static let inPlace = ForecastSimulations(finished: nil)

    /// Rows that change under every pass must not hold a request up for ever.
    private static let maxPasses = 4

    /// `simulate`'s result, whose inputs `key` spells out.
    func result<Value: Sendable>(
        _ key: String, _ simulate: @escaping @Sendable () throws -> Value
    ) throws -> Value {
        guard let finished else { return try simulate() }
        if let value = finished[key] as? Value { return value }
        throw Needed(key: key, simulate: simulate)
    }

    /// `body`'s answer, with its simulations worked out between the reads.
    @concurrent static func run<Answer: Sendable>(
        _ read: @Sendable (@Sendable (BackendSession) throws -> Answer) async throws -> Answer,
        _ body: @escaping @Sendable (BackendSession, ForecastSimulations) throws -> Answer
    ) async throws -> Answer {
        var finished: [String: any Sendable] = [:]
        for _ in 1..<maxPasses {
            let simulations = ForecastSimulations(finished: finished)
            do {
                return try await read { session in try body(session, simulations) }
            } catch let needed as Needed {
                finished[needed.key] = try needed.simulate()
                try Task.checkCancellation()
            }
        }
        return try await read { session in try body(session, .inPlace) }
    }
}
