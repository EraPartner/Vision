import VisionNativeCore

@testable import VisionBackend

extension NetworkPolicyFetcher {
    /// A stub behind the privacy gate with the default policy, for a test that builds one
    /// provider service alone. The app's own come from `AppDependencies`, gated by the database.
    static func open(_ base: any ProviderFetching, source: NetworkPolicy.Source = .marketData) -> Self {
        Self(base, source: source, policy: { .defaults })
    }
}
