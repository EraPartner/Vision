import Foundation
import Testing
import VisionNativeCore

@Suite struct NativeTextFamilyTests {
    private static func texts(_ language: String) throws -> Set<String> {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/VisionNativeUI/Resources/Strings")
        let data = try Data(contentsOf: folder.appending(path: "\(language).json"))
        return try Set(JSONDecoder().decode([String: String].self, from: data).keys)
    }

    @Test func bothLanguagesHaveTheTextsOfEveryFamily() throws {
        let english = try Self.texts("en")
        let dutch = try Self.texts("nl")
        for family in NativeTextFamily.allCases {
            let ends = family.rawValue.split(separator: "*", omittingEmptySubsequences: false)
            try #require(ends.count == 2, "\(family.rawValue) needs one *")
            func values(_ keys: Set<String>) -> Set<String> {
                keys.filter { $0.hasPrefix(ends[0]) && $0.hasSuffix(ends[1]) && $0.count > family.rawValue.count - 1 }
            }
            #expect(values(english).count > 1, "no texts for \(family.rawValue)")
            #expect(values(english) == values(dutch), "\(family.rawValue) differs between the languages")
        }
    }

    @Test func theValueTakesThePlaceOfTheMark() {
        #expect(NativeTextFamily.portfolioAssetClass.key("etf") == "portfolio.assetClass.etf")
        #expect(NativeTextFamily.taxHistoricalBannerTitle.key("frozen") == "tax.historical.banner.frozenTitle")
    }
}
