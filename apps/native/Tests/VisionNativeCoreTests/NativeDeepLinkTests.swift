import Foundation
import Testing

@testable import VisionNativeCore

/// `vision://open<link>` share links, through the one `DestinationURL` codec (ADR-278).
@Suite struct NativeDeepLinkTests {
    @Test func aCopiedShareLinkOpensItsDestination() throws {
        let shared = DestinationURL.Link(.researchChartBuilder(sharedChart: "a b+c/="))
        let link = try #require(DestinationURL.url(shared, scheme: "vision"))
        #expect(link.absoluteString.hasPrefix("vision://open/research/charts?"))
        #expect(DestinationURL.decode(url: link, scheme: "vision") == shared)
        let copied = try #require(URL(string: DestinationURL.linkOrigin(scheme: "vision") + "/research/charts?chart=x&keep=1"))
        #expect(DestinationURL.decode(url: copied, scheme: "vision")?.destination == .researchChartBuilder(sharedChart: "x"))
    }

    @Test func otherSchemesHostsAndMalformedLinksAreRefused() throws {
        for raw in [
            "vision-demo://open/research/charts", "http://open/research/charts", "vision://other/research/charts",
            "vision://open/research/charts#x", "vision://user@open/home", "vision://open:80/home",
            "vision://open//evil.example/path",
        ] {
            let url = try #require(URL(string: raw))
            #expect(DestinationURL.decode(url: url, scheme: "vision") == nil, "\(raw)")
        }
    }

    @Test func aBareLinkOpensHome() throws {
        let url = try #require(URL(string: "vision://open"))
        #expect(DestinationURL.decode(url: url, scheme: "vision")?.destination == .home(.init()))
    }

    @Test func eachVariantHasItsOwnScheme() {
        #expect(NativeVariant.standard.urlScheme == "vision")
        #expect(NativeVariant.demo.urlScheme == "vision-demo")
    }
}
