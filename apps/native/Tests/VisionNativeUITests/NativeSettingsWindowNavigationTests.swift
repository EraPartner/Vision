import Testing
import VisionNativeCore

@testable import VisionNativeUI

struct NativeSettingsWindowNavigationTests {
    private let strings = CatalogStrings(language: .en)

    @Test func theSectionsAreTheOnesLinksName() {
        #expect(NativeSettingsWindowSection.allCases.map(\.rawValue) == DestinationURL.settingsSections)
        #expect(NativeSettingsWindowSection(rawValue: "insights") == nil)
        #expect(NativeSettingsWindowSection(rawValue: "statistics")?.titleKey == .settingsSectionStatistics)
    }

    @Test func aSearchFindsSectionsByNameAndByTheirSettings() {
        #expect(NativeSettingsWindowSection.general.matches("", strings: strings) == [])
        #expect(NativeSettingsWindowSection.general.matches("  ", strings: strings) == [])
        #expect(NativeSettingsWindowSection.general.matches("gen", strings: strings) == [])
        #expect(NativeSettingsWindowSection.general.matches("langu", strings: strings) == ["Language"])
        #expect(NativeSettingsWindowSection.backup.matches("folder", strings: strings) == ["Backup folder"])
        #expect(NativeSettingsWindowSection.backup.matches("language", strings: strings) == nil)
    }

    @Test func everySettingBelongsToOneSection() {
        let keys = NativeSettingsWindowSection.allCases.flatMap(\.settingKeys)
        #expect(Set(keys).count == keys.count)
    }
}
