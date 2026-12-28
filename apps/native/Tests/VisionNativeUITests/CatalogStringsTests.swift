import Foundation
import Testing
import VisionNativeCore
@testable import VisionNativeUI

/// The String Catalog (Resources/Strings/<language>.json), which Swift owns (ADR-280): every
/// language holds the same keys, each resolves, and every key the app's registries use exists.
@Suite struct CatalogStringsTests {
    static let stringsDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/VisionNativeUI/Resources/Strings")

    static func table(_ language: NativeLanguage) throws -> [String: String] {
        let url = stringsDirectory.appendingPathComponent("\(language.rawValue).json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try #require((object as? [String: Any])?.compactMapValues { $0 as? String })
    }

    @Test func everyLanguageHasTheSameKeys() throws {
        let english = Set(try Self.table(.en).keys)
        #expect(english.count > 40)
        for language in NativeLanguage.allCases {
            let keys = Set(try Self.table(language).keys)
            #expect(english.subtracting(keys).isEmpty, "\(language.rawValue) lacks \(english.subtracting(keys).sorted())")
            #expect(keys.subtracting(english).isEmpty, "\(language.rawValue) adds \(keys.subtracting(english).sorted())")
        }
    }

    @Test(arguments: NativeLanguage.allCases)
    func everyKeyResolvesToItsText(_ language: NativeLanguage) throws {
        let table = try Self.table(language)
        let strings = CatalogStrings(language: language)
        for (key, text) in table {
            #expect(strings.contains(key), "\(language.rawValue): \(key) is missing from the catalog")
            #expect(strings.t(key) == text, "\(language.rawValue): \(key)")
        }
    }

    /// The backend writes its messages in English; the Dutch app shows them in Dutch (ADR-305).
    @Test func aBackendMessageIsShownInTheLanguageOfTheApp() {
        let message = "A file is required"
        #expect(CatalogStrings(language: .en).authored(message) == message)
        #expect(CatalogStrings(language: .nl).authored(message) == "Kies een bestand")
        #expect(CatalogStrings(language: .nl).authored("Not a message of the app") == "Not a message of the app")
    }

    @Test func everyNativeKeyIsInTheCatalog() throws {
        let keys = Set(try Self.table(.en).keys)
        var used = Set(NavigationRegistry.allItems.map(\.titleKey))
        used.formUnion(NavigationRegistry.sections.compactMap(\.labelKey))
        used.formUnion([NavigationRegistry.adminSection.labelKey].compactMap { $0 })
        used.formUnion([NavigationRegistry.settingsTitleKey, "nav.primary", "common.error", "common.retry"])
        used.formUnion(["admin.providers.never"])
        // Keys the screens build from a value, so no text search for the whole key finds them.
        used.formUnion(NetWorthColumn.allCases.flatMap { [$0.titleKey, $0.seriesLabelKey] })
        for name in [
            "adjustment.kind.yield_reversal", "adjustment.kind.asset_fee", "adjustment.basis.zero_yield_only",
            "adjustment.basis.carried", "existingId",
        ] {
            used.insert("portfolioImport.session.\(name)")
        }
        #expect(used.subtracting(keys).isEmpty, "\(used.subtracting(keys).sorted())")
    }

    @Test func pluralKeysFollowTheCount() {
        let en = CatalogStrings(language: .en)
        let nl = CatalogStrings(language: .nl)
        #expect(en.tc("dbEditor.pendingCount", 1) == "1 pending change")
        #expect(en.tc("dbEditor.pendingCount", 3) == "3 pending changes")
        #expect(nl.tc("dbEditor.pendingCount", 1) == "1 openstaande wijziging")
        #expect(nl.tc("dbEditor.pendingCount", 2) == "2 openstaande wijzigingen")
        #expect(en.tc("dbEditor.rowsOnPage", 0) == "0 rows on this page")
        #expect(nl.tc("dbEditor.rowsOnPage", 1) == "1 rij op deze pagina")
        #expect(nl.tc("dbEditor.rowsOnPage", 100) == "100 rijen op deze pagina")
    }

    @Test func dutchDiffersFromEnglishAndPlaceholdersAreFilled() {
        let en = CatalogStrings(language: .en)
        let nl = CatalogStrings(language: .nl)
        #expect(en.t("exchangeRates.title") != nl.t("exchangeRates.title"))
        let filled = en.t("exchangeRates.fetchedAt", ["date": "09/10/2026 15:05"])
        #expect(filled.contains("09/10/2026 15:05") && !filled.contains("{date}"))
        #expect(en.t("no.such.key") == "no.such.key")
        #expect(!en.contains("no.such.key"))
    }
}
