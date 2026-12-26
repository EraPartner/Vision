import Testing
@testable import VisionNativeCore

/// The notifications for work that ends while another app is in front.
@Suite struct FinishedWorkTests {
    private static let all: [FinishedWork] = [.answer("a1"), .investigation, .statementImport]

    @Test func everyNotificationIsClearedAndOpensItsPage() {
        #expect(Set(Self.all.map(\.id)) == Set(FinishedWork.ids))
        #expect(Self.all.map { DestinationURL.encode($0.destination) }.allSatisfy { $0.hasPrefix("/") })
        #expect(DestinationURL.encode(FinishedWork.answer("a1").destination).contains("a1"))
    }
}
