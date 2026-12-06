public import Foundation

/// `<scheme>://open<route>`: the link Chart Builder copies to share a chart, which opens the
/// app at that route. The Electron app shared `http://localhost:<port>/…`, a page its backend
/// served; the Swift app serves no page (ADR-272), so it registers a URL scheme instead.
public enum NativeDeepLink {
    public static let host = "open"

    /// What a shared route is appended to: `vision://open`.
    public static func origin(scheme: String) -> String {
        "\(scheme)://\(host)"
    }

    /// The app route a link names; `nil` for another scheme or host, or for a route
    /// `NativeRoute` refuses.
    public static func route(from url: URL, scheme: String) -> NativeRoute? {
        guard url.scheme?.lowercased() == scheme.lowercased(), url.host?.lowercased() == host,
            url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        return NativeRoute(components.percentEncodedQuery.map { "\(path)?\($0)" } ?? path)
    }
}
