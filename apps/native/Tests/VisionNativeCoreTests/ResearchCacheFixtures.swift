import Foundation

@testable import VisionNativeCore

extension ResearchReadCache {
    /// A cache whose clock stands still. Answers stay fresh for a minute of real time otherwise, and
    /// a test that counts requests takes longer than that on a slow runner with the Thread Sanitizer.
    static func unaging() -> ResearchReadCache {
        let instant = Date()
        return ResearchReadCache(now: { instant })
    }
}
