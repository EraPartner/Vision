import Foundation
import VisionNativeCore

/// The work the app does behind its screens (ADR-286): the warmup with its hourly and daily
/// jobs, the analysis monitors, and the AI investigations that were running when the app last
/// quit. It belongs to one database file: a restore puts another file behind the connection, and
/// everything here starts over on it, as it did when a restore restarted the Bun process.
public actor BackgroundWork {
    /// `startAnalysisMonitorScheduler`'s 60-second interval.
    static let monitorInterval: Duration = .seconds(60)

    private let services: InProcessBackend.AppDependencies
    private var warmup: WarmupTasks.WarmupPlanHandle?
    private var monitors: Task<Void, Never>?

    public init(services: InProcessBackend.AppDependencies) {
        self.services = services
    }

    /// Starts everything on the open database and returns once the materialized views settled,
    /// which the launch waits for. Call it once.
    public func start() async {
        await services.database.setOnReopen { [weak self] replaced in
            Task { await self?.reopened(replaced: replaced) }  // lint:allow fire-and-forget-task the database actor must not wait for the restart
        }
        let status = WarmupStatusBox()
        Task { await self.run(status) }  // lint:allow fire-and-forget-task the launch waits for its views only, below
        await WarmupAdapters.materializedViewsSettled(status)
    }

    /// After a restore everything starts over on the new file. After a backup's quiet window the
    /// timers go on, but the investigations it interrupted do not resume by themselves.
    private func reopened(replaced: Bool) async {
        if replaced {
            await run(WarmupStatusBox())
        } else {
            await services.database.epoch.pin { await resumeInvestigations() }
        }
    }

    private func run(_ status: WarmupStatusBox) async {
        stop()
        // Every timer and task below inherits the pin, so none of them outlives this file, and
        // what they write reaches the screen in front.
        await services.database.epoch.pin {
            await DataChanges.$behindTheScreen.withValue(true) {
                monitors = startMonitors()
                await resumeInvestigations()
                warmup = await WarmupAdapters.startWarmup(services: services, status: status)
            }
        }
    }

    /// Ends the timers; work already in a database body finishes.
    func stop() {
        monitors?.cancel()
        for timer in [
            warmup?.exchangeRateRefresh, warmup?.quotesRefresh, warmup?.cashflowForecastRefresh,
            warmup?.holdingGapBackfill, warmup?.startupPriceRefreshTimer,
        ] {
            timer?.cancel()
        }
        monitors = nil
        warmup = nil
    }

    /// `startAnalysisMonitorScheduler` of `startup/analysisMonitorScheduler.ts`: one catch-up
    /// tick, then a bounded local check every 60 seconds. A tick still running skips the next one;
    /// missed periods are not replayed.
    private func startMonitors() -> Task<Void, Never> {
        let (database, research) = (services.database, services.research)
        return Task(priority: .utility) {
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
                    DiagnosticLog.shared.failure("analysis monitors", error)
                }
                try? await Task.sleep(for: Self.monitorInterval)
            }
        }
    }

    /// `resumeRecoverableInvestigations`: starts the run of every queued or running job no
    /// cancel was requested for, without waiting for them.
    private func resumeInvestigations() async {
        do {
            let ids = try await services.database.run { session in
                try AiInvestigationRepository.listRecoverableJobIds(session)
            }
            let investigations = services.investigations
            for id in ids {
                Task(priority: .utility) {  // lint:allow fire-and-forget-task the job's state lands in its row, and a restore ends it through the pin
                    do {
                        _ = try await investigations.run(id: id)
                    } catch {
                        DiagnosticLog.shared.failure("investigation resume", error)
                    }
                }
            }
        } catch {
            DiagnosticLog.shared.failure("investigation recovery", error)
        }
    }
}
