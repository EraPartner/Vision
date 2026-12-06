import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct NativeDeepLinkTests {
    @Test func aCopiedShareLinkOpensItsRoute() throws {
        let route = NativeRoute(
            path: "/research/charts", query: [.init(name: "chart", value: "a b+c/="), .init(name: "keep", value: "1")])
        let link = try #require(URL(string: NativeDeepLink.origin(scheme: "vision") + route.string))
        #expect(link.absoluteString.hasPrefix("vision://open/research/charts?"))
        #expect(NativeDeepLink.route(from: link, scheme: "vision") == route)
    }

    @Test func otherSchemesHostsAndMalformedRoutesAreRefused() throws {
        for raw in [
            "vision-demo://open/research/charts", "http://open/research/charts", "vision://other/research/charts",
            "vision://open/research/charts#x", "vision://user@open/home", "vision://open:80/home",
            "vision://open//evil.example/path",
        ] {
            let url = try #require(URL(string: raw))
            #expect(NativeDeepLink.route(from: url, scheme: "vision") == nil, "\(raw)")
        }
    }

    @Test func aBareLinkOpensHome() throws {
        let url = try #require(URL(string: "vision://open"))
        #expect(NativeDeepLink.route(from: url, scheme: "vision")?.path == "/")
    }

    @Test func eachVariantHasItsOwnScheme() {
        #expect(NativeVariant.standard.urlScheme == "vision")
        #expect(NativeVariant.demo.urlScheme == "vision-demo")
    }
}
