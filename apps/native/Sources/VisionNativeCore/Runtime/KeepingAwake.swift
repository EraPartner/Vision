import Foundation

/// Runs work the user waits for, or that writes the database or a backup (ADR-295). Until it ends
/// macOS neither lets an idle Mac sleep nor slows the app down behind other windows, and `reason`
/// names it in Activity Monitor and `pmset -g assertions`.
func keepingAwake<T>(
    _ reason: String, isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T
) async rethrows -> T {
    #if canImport(Darwin)
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
        defer { ProcessInfo.processInfo.endActivity(activity) }
    #endif
    return try await work()
}
