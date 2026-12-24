import Foundation
import Synchronization
import VisionNativeCore

/// The investigations running in the background of this process. Starting one answers at once and
/// the screen follows its row, so a run always leaves the row in a state the screen can stop at,
/// also when it fails or is stopped.
extension AiInvestigationService {
    /// Each job's newest run, by database and job. A run that ends takes its own entry out.
    private static let runs = Mutex<[String: (token: UUID, task: Task<Void, Never>)]>([:])

    private func runKey(_ id: String) -> String { "\(ObjectIdentifier(database).hashValue)|\(id)" }

    /// Runs the job in the background, after a run of the same job that is about to end. The run
    /// keeps the caller's database, so a restore ends it.
    func start(id: String, skipAttemptedExternal: Bool = false) {
        let (key, token) = (runKey(id), UUID())
        Self.runs.withLock { runs in
            let previous = runs[key]?.task
            let task = Task {
                await previous?.value
                do {
                    _ = try await run(id: id, skipAttemptedExternal: skipAttemptedExternal)
                    _ = try await settle(id: id)
                } catch {
                    await fail(id: id, error)
                }
                Self.runs.withLock { if $0[key]?.token == token { $0[key] = nil } }
            }
            runs[key] = (token, task)
        }
    }

    func isRunning(id: String) -> Bool { Self.runs.withLock { $0[runKey(id)] != nil } }

    /// Resumes the job and runs it again. The answer is the job as it now waits for its run: a job
    /// that had ended goes back in line, so whoever follows it sees the new run end.
    func restart(id: String, clarification: String?, scope: WireValue?) async throws -> AiInvestigationRepository.Job? {
        let wasIdle = try await job(id)?.isIdle ?? false
        guard let job = try await resume(id: id, clarification: clarification, scope: scope) else { return nil }
        guard wasIdle else {
            if !job.hasEnded, !isRunning(id: id) { start(id: id, skipAttemptedExternal: true) }
            return job
        }
        let queued = try await database.run { try AiInvestigationRepository.requeue($0, id: id) }
        if queued != nil { start(id: id, skipAttemptedExternal: true) }
        return queued ?? job
    }

    /// Cancels the job, stops its run and waits for it to let go. Answers the cancelled job, also
    /// one without a run, such as a job that waits for a clarification.
    func stop(id: String) async throws -> AiInvestigationRepository.Job? {
        guard try await cancel(id: id) != nil else { return nil }
        if let run = Self.runs.withLock({ $0[runKey(id)]?.task }) {
            run.cancel()
            await run.value
        }
        return try await settle(id: id)
    }

    /// Deletes the job and stops its run.
    func remove(id: String) async throws -> Bool {
        let deleted = try await delete(id: id)
        Self.runs.withLock { $0[runKey(id)]?.task.cancel() }
        return deleted
    }

    /// Ends a job whose cancellation no run took to its end. Answers the job as it stands.
    private func settle(id: String) async throws -> AiInvestigationRepository.Job? {
        try await database.run { session in
            guard let job = try AiInvestigationRepository.getJob(session, id: id), job.cancelRequestedAt != nil,
                !job.hasEnded
            else { return try AiInvestigationRepository.getJob(session, id: id) }
            return try AiInvestigationRepository.finishJob(
                session, id: id, state: "cancelled", result: nil,
                error: .object(WireObject([("code", .string("CANCELLED"))])))
        }
    }

    /// Records a run that ended without an answer. A run of a replaced database, or of a job that
    /// was deleted, has nothing to record.
    private func fail(id: String, _ error: any Error) async {
        do {
            let failure = WireObject([
                ("code", .string("INVESTIGATION_FAILED")), ("message", .string(failureText(error))),
            ])
            let job = try await database.run {
                try AiInvestigationRepository.finishJob(
                    $0, id: id, state: "failed", result: nil, error: .object(failure))
            }
            if job != nil { DiagnosticLog.shared.failure("investigation", error) }
        } catch is CancellationError {
        } catch {
            DiagnosticLog.shared.failure("investigation", error)
        }
    }
}

extension AiInvestigationService.Failure: LocalizedError {
    var errorDescription: String? { message }
}
