import SwiftUI
import VisionNativeCore

/// Keep unknown counts distinct from zero and identify incomplete source dates.
struct ImportReviewFacts: View {
    let shell: NativeShellModel
    let dates: [String?]
    let institutions: [String]
    let duplicates: Int?
    let needsReview: Int
    private var strings: any Localizing { shell.strings }

    private var span: String {
        let days = dates.compactMap { text in text.flatMap { CalendarDay(String($0.prefix(10))) } }
        guard let first = days.min(), let last = days.max() else { return strings.t(.inspectionMissing) }
        let format = shell.settings.dateFormat
        let start = PlannedDay(first).text(format: format)
        let range = first == last ? start : start + " – " + PlannedDay(last).text(format: format)
        return days.count == dates.count ? range : range + " (\(days.count)/\(dates.count))"
    }

    var body: some View {
        let names = Set(institutions.filter { !$0.isEmpty }).sorted().joined(separator: " · ")
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(strings.t(.accountsFieldInstitution), value: names.isEmpty ? strings.t(.inspectionMissing) : names)
            LabeledContent(strings.t(.importReviewDateRange), value: span)
            LabeledContent(strings.t(.importReviewNeedsReview), value: String(needsReview))
            if let duplicates {
                LabeledContent(strings.t(.portfolioImportSessionActionsDuplicate), value: String(duplicates))
            } else {
                Text(strings.t(.importReviewDuplicatesAtCommit)).foregroundStyle(.secondary)
            }
        }
        .font(.visionCallout.monospacedDigit())
        .fixedSize(horizontal: false, vertical: true)
    }
}
