import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The typed import runs of ADR-276: each pipeline event becomes the screen's progress panel,
/// its one terminal outcome, or its failure, with no event-stream text between them.
@Suite struct BackendStreamStepTests {
    @Test func transactionImportProgressCompletionReviewAndFailureMapToTheScreenSteps() {
        let progress = BackendImportsService.step(
            .progress(
                ImportUploadsArea.PipelineProgress(
                    phase: "importing", current: 2, total: 4, imported: 1, duplicates: 1, errors: nil),
                percent: 50))
        #expect(
            progress
                == .progress(
                    ImportProgress(phase: .importing, current: 2, total: 4, imported: 1, duplicates: 1, percent: 50)))

        let complete = BackendImportsService.step(
            .complete(
                ImportUploadsArea.PipelineResult(
                    batchId: 3, total: 5, requiresReview: false, imported: 4, duplicates: 1, errors: 0,
                    matchSourceCounts: ImportUploadsArea.MatchSourceCounts())))
        #expect(
            complete
                == .finished(
                    .completed(
                        ImportCompletion(
                            total: 5, imported: 4, duplicates: 1, errors: 0, batchId: ImportBatchNumericID(3))),
                    ImportProgress(phase: .complete, imported: 4, duplicates: 1, errors: 0, percent: 100)))

        let review = BackendImportsService.step(
            .reviewRequired(batchId: 42, matchSourceCounts: ImportUploadsArea.MatchSourceCounts(), percent: 100))
        #expect(
            review
                == .finished(
                    .reviewRequired(batchId: ImportBatchNumericID(42)),
                    ImportProgress(phase: .reviewRequired, percent: 100)))

        #expect(
            BackendImportsService.step(.failure(detail: "No rows found", code: "VALIDATION_ERROR"))
                == .failed(ImportStreamFailure(detail: "No rows found")))
        #expect(
            BackendImportsService.step(.failure(detail: "  ", code: "INTERNAL_SERVER_ERROR"))
                == .failed(ImportStreamFailure(detail: "Import failed")))
    }

    @Test func portfolioImportStagesAtSeventyAndCommitsAtOneHundred() throws {
        let staged = try BackendPortfolioImportUploads.step(
            .finished(
                PortfolioImportUploadsArea.PipelineResult(
                    batchId: 8, total: 5, skipped: 1, requiresReview: true, matchSourceCounts: [:], imported: nil,
                    duplicates: nil, errors: nil)))
        #expect(
            staged
                == .finished(
                    try PortfolioImportOutcome(
                        batchId: PortfolioImportBatchNumericID(8), total: nil, skipped: 1, imported: 0,
                        duplicates: 0, errors: 0, status: "review_required", requiresReview: true),
                    ImportProgress(phase: .reviewRequired, percent: 70)))

        let committed = try BackendPortfolioImportUploads.step(
            .finished(
                PortfolioImportUploadsArea.PipelineResult(
                    batchId: 9, total: 3, skipped: 0, requiresReview: false, matchSourceCounts: [:], imported: 2,
                    duplicates: 0, errors: 1)))
        #expect(
            committed
                == .finished(
                    try PortfolioImportOutcome(
                        batchId: PortfolioImportBatchNumericID(9), total: nil, skipped: 0, imported: 2,
                        duplicates: 0, errors: 1, status: "completed_with_errors", requiresReview: false),
                    ImportProgress(phase: .complete, imported: 2, duplicates: 0, errors: 1, percent: 100)))
    }
}
