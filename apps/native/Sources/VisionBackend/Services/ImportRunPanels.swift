import VisionNativeCore

/// The progress panels of an import on their way to the screen: they arrive while the import
/// runs, in order, and those already sent stay sent when it then fails (Astra report 9 #25).
/// The transaction import and the portfolio import share this.
enum ImportRunPanels {
    /// Runs `work`, which reports each panel as it happens, and returns when the last one has
    /// been delivered.
    static func deliver<Outcome: Sendable>(
        to onProgress: @escaping @Sendable (ImportProgress) async -> Void,
        during work: (_ report: @escaping @Sendable (ImportProgress) -> Void) async throws -> Outcome
    ) async throws -> Outcome {
        let (panels, continuation) = AsyncStream<ImportProgress>.makeStream()
        let delivery = Task {  // lint:allow fire-and-forget-task awaited below on every path; it ends when the stream finishes
            for await panel in panels { await onProgress(panel) }
        }
        let result: Result<Outcome, any Error>
        do {
            result = .success(try await work { continuation.yield($0) })
        } catch {
            result = .failure(error)
        }
        continuation.finish()
        await delivery.value
        return try result.get()
    }

    /// The panel of one pipeline report.
    static func panel(_ progress: ImportUploadsArea.PipelineProgress) -> ImportProgress {
        ImportProgress(
            phase: ImportPhase(rawValue: progress.phase), current: progress.current, total: progress.total,
            imported: progress.imported ?? 0, duplicates: progress.duplicates ?? 0,
            errors: progress.errors ?? 0, percent: ImportUploadsArea.progressToPercent(progress).percent)
    }
}
