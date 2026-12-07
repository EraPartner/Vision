public import Foundation
public import VisionNativeCore

/// The app's live backend with the dependencies its native screen services share with the
/// envelope routes (ADR-275): one response-cache set, one view refresher, one follow-ups
/// funnel, so a native call and an envelope call of the same area see the same caches and
/// schedule the same refills.
public extension InProcessBackend {
    struct AppDependencies: Sendable {
        public let database: BackendDatabase
        public let backend: InProcessBackend
        public let followUps: LedgerFollowUps
        public let caches: BackendResponseCaches
        public let views: MaterializedViewRefresher

        init(
            database: BackendDatabase, backend: InProcessBackend, followUps: LedgerFollowUps,
            caches: BackendResponseCaches, views: MaterializedViewRefresher
        ) {
            self.database = database
            self.backend = backend
            self.followUps = followUps
            self.caches = caches
            self.views = views
        }
    }

    static func liveForApp(
        database: BackendDatabase, fetcher: (any ProviderFetching)? = nil
    ) -> AppDependencies {
        let views = MaterializedViewRefresher(database: database)
        let followUps = LedgerFollowUps(database: database, views: views)
        let caches = BackendResponseCaches()
        let backend = live(
            database: database, fetcher: fetcher ?? URLSessionProviderFetcher(), views: views, caches: caches)
        return AppDependencies(
            database: database, backend: backend, followUps: followUps, caches: caches, views: views)
    }
}
