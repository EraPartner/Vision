import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The two import runs as the screens see them: panels while the run goes on, then one ending
/// with the panel it leaves.
@Suite struct ImportRunPanelTests {
    @Test func aPipelineReportBecomesAPanel() {
        let panel = ImportRunPanels.panel(
            .init(phase: "matching", current: 2, total: 4, imported: 1, duplicates: 1, errors: nil))
        #expect(
            panel == ImportProgress(phase: .matching, current: 2, total: 4, imported: 1, duplicates: 1, percent: 63))
    }

    @Test(.timeLimit(.minutes(15))) func panelsArriveWhileTheImportRuns() async throws {
        let (arrived, arrival) = AsyncStream<Int>.makeStream()
        let outcome = try await ImportRunPanels.deliver(to: { arrival.yield($0.percent) }) { report in
            var seen = arrived.makeAsyncIterator()
            report(ImportProgress(phase: .staging, percent: 10))
            // The run waits for its own panel: it would never end if panels came only afterwards.
            #expect(await seen.next() == 10)
            report(ImportProgress(phase: .matching, percent: 60))
            #expect(await seen.next() == 60)
            return "done"
        }
        #expect(outcome == "done")
    }

    @Test func panelsSentBeforeAFailureAreDeliveredFirst() async {
        let percents = Mutex<[Int]>([])
        await #expect(throws: DomainError.validation("No rows found")) {
            try await ImportRunPanels.deliver(to: { panel in percents.withLock { $0.append(panel.percent) } }) {
                report -> Bool in
                for percent in [5, 40] { report(ImportProgress(phase: .staging, percent: percent)) }
                throw DomainError.validation("No rows found")
            }
        }
        #expect(percents.withLock { $0 } == [5, 40])
    }

    @Test func aTransactionImportEndsCompleteOrWaitingForReview() {
        let complete = BackendImportsService.ending(
            .init(
                batchId: 3, total: 5, requiresReview: false, imported: 4, duplicates: 1, errors: 0,
                matchSourceCounts: .init()))
        #expect(
            complete.0
                == .completed(ImportCompletion(total: 5, imported: 4, duplicates: 1, errors: 0, batchId: 3)))
        #expect(complete.1 == ImportProgress(phase: .complete, imported: 4, duplicates: 1, errors: 0, percent: 100))

        let review = BackendImportsService.ending(
            .init(batchId: 42, total: 5, requiresReview: true, matchSourceCounts: .init()))
        #expect(review.0 == .reviewRequired(batchId: 42))
        #expect(review.1 == ImportProgress(phase: .reviewRequired, percent: 100))
    }

    @Test func aPortfolioImportStagesAtSeventyAndCommitsAtOneHundred() throws {
        let staged = try BackendPortfolioImportService.ending(
            .init(
                batchId: 8, total: 5, skipped: 1, requiresReview: true, matchSourceCounts: [:], imported: nil,
                duplicates: nil, errors: nil))
        #expect(
            try staged.0
                == PortfolioImportOutcome(
                    batchId: 8, total: nil, skipped: 1, imported: 0, duplicates: 0, errors: 0,
                    status: "review_required", requiresReview: true))
        #expect(staged.1 == ImportProgress(phase: .reviewRequired, percent: 70))

        let committed = try BackendPortfolioImportService.ending(
            .init(
                batchId: 9, total: 3, skipped: 0, requiresReview: false, matchSourceCounts: [:], imported: 2,
                duplicates: 0, errors: 1))
        #expect(
            try committed.0
                == PortfolioImportOutcome(
                    batchId: 9, total: nil, skipped: 0, imported: 2, duplicates: 0, errors: 1,
                    status: "completed_with_errors", requiresReview: false))
        #expect(
            committed.1 == ImportProgress(phase: .complete, imported: 2, duplicates: 0, errors: 1, percent: 100))
    }
}
