/// Work that an event starts and nobody waits for: a click, a menu command, a notification of the
/// system. It runs on the main actor and always to its end, also when the view or the window that
/// started it has gone.
///
/// The closure cannot throw, so a failure is shown or logged where it happens; a plain `Task` would
/// drop it. Work that must stop with its view belongs in `.task`, and work that a newer request
/// replaces keeps its `Task` to cancel it.
public enum EventTask: Sendable {
    public static func start<Result>(_ work: @escaping @MainActor () async -> Result) {
        // lint:allow fire-and-forget-task the events of the app, which run to their end
        Task { @MainActor in _ = await work() }
    }
}
