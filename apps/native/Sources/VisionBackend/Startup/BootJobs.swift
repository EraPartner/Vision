import Foundation

/// The two boot duties of the Bun entry point (`apps/node-backend/src/main.ts` `start()`)
/// that sit outside `runWarmupTasks` (P29, ADR-272): the analysis monitor scheduler and the
/// resume of recoverable AI investigations. The Swift app runs them for an in-process
/// launch, beside `WarmupAdapters.startWarmup`.
public enum BootJobs {
    /// `startAnalysisMonitorScheduler`'s 60-second interval.
    static let monitorInterval: Duration = .seconds(60)

    /// `startAnalysisMonitorScheduler` of `startup/analysisMonitorScheduler.ts`: one startup
    /// catch-up, then a bounded local check every 60 seconds. A tick still running skips the
    /// next one; missed periods are not replayed. Cancel the task to stop it.
    @discardableResult
    public static func startAnalysisMonitorScheduler(
        database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher()
    ) -> Task<Void, Never> {
        // The chart fetch of benchmark-history analyses, before the tick's session (Astra audit-102 #51).
        let research = ResearchStack(
            database: database, fetcher: fetcher, keys: ResearchProviderKeyService(database: database))
        return Task.detached(priority: .utility) {
            while !Task.isCancelled {
                do {
                    let plans = try await database.run { session in
                        AnalysisMonitorChecks.financialPlans(
                            session, monitorIds: try AnalysisMonitorChecks.dueIds(session))
                    }
                    _ = try await AnalysisFinancialDatasets.withBenchmarks(plans, research: research) {
                        try await database.run { session in try AnalysisMonitorChecks.checkDue(session) }
                    }
                } catch {
                    fputs("[analysis-monitors] Analysis monitor scheduler failed: \(error)\n", stderr)
                }
                try? await Task.sleep(for: monitorInterval)
            }
        }
    }

    /// `resumeRecoverableInvestigations`: starts the run of every queued or running job no
    /// cancel was requested for, without waiting for them. Returns how many it started.
    @discardableResult
    public static func resumeRecoverableInvestigations(
        database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher()
    ) async -> Int {
        let ids: [String]
        do {
            ids = try await database.run { session in try AiInvestigationRepository.listRecoverableJobIds(session) }
        } catch {
            fputs("[ai-investigations] AI investigation recovery failed; jobs remain resumable: \(error)\n", stderr)
            return 0
        }
        guard !ids.isEmpty else { return 0 }
        // The same composition `InProcessBackend.live` registers the investigation routes over.
        let research = ResearchStack(
            database: database, fetcher: fetcher, keys: ResearchProviderKeyService(database: database))
        let stack = AiChatStack.live(fetcher: fetcher, database: database)
        let service = AiInvestigationService(database: database, stack: stack, research: research)
        for id in ids {
            Task.detached(priority: .utility) { _ = try? await service.run(id: id) }
        }
        return ids.count
    }
}
