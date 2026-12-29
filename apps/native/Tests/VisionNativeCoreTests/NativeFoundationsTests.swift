import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct NativeAppSettingsTests {
    @Test func migrateKeepsValidFieldsAndDefaultsTheRest() {
        let raw = JSONValue.object([
            "dateFormat": .string("DD.MM.YYYY"), "numberFormat": .string("in"), "showDecimalPlaces": .int(0),
            "adminMode": .bool(true), "colorblindGainLoss": .bool(true), "unrelated": .string("x"),
        ])
        let settings = NativeAppSettings.migrate(raw)
        #expect(
            settings
                == NativeAppSettings(
                    dateFormat: .dayMonthYearDot, numberFormat: .in, showDecimalPlaces: 0, adminMode: true,
                    colorblindGainLoss: true))
        let mixed = NativeAppSettings.migrate(
            .object([
                "dateFormat": .string("YYYY-MM-DD"), "showDecimalPlaces": .int(42), "adminMode": .bool(true),
                "colorblindGainLoss": .string("yes"),
            ]))
        #expect(mixed == NativeAppSettings(dateFormat: .isoDate, adminMode: true))
        let invalid = NativeAppSettings.migrate(.object(["dateFormat": .string("YY"), "numberFormat": .int(1)]))
        #expect(invalid == .defaults)
        #expect(NativeAppSettings.migrate(.string("nope")) == .defaults)
        #expect(NativeAppSettings.migrate(nil) == .defaults)
    }

    @Test func modelDefaultsRetainTheDistinctWebMigrationRules() {
        let raw = NativeAppSettings.migrate(.object(["aiDefaultModel": .string("")]))
        #expect(raw.aiDefaultModel == "")
        let invalid = NativeAppSettings.migrate(.object(["aiDefaultModel": .int(123)]))
        #expect(invalid.aiDefaultModel == nil)
        #expect(NativeAppSettings.defaults.aiDefaultModel == nil)
    }

    @Test func assetLogosStayOffUntilTheUserTurnsThemOn() {
        #expect(NativeAppSettings.defaults.assetLogos == false)
        #expect(NativeSettingsDefaults.app["assetLogos"] == .bool(false))
        #expect(NativeAppSettings.migrate(.object(["assetLogos": .bool(true)])).assetLogos)
        #expect(NativeAppSettings.migrate(.object(["assetLogos": .string("yes")])).assetLogos == false)
    }

    @Test func privacyFieldsReadPerFieldAndOfflineModeStopsShellRequests() {
        #expect(NativeAppSettings.defaults.network == .defaults)
        #expect(NativeAppSettings.defaults.checksForUpdatesAutomatically)
        let settings = NativeAppSettings.migrate(
            .object([
                "offlineMode": .bool(true), "networkMarketData": .bool(false), "priceRefresh": .string("daily"),
                "updateCheck": .string("never"), "assetLogos": .bool(true),
            ]))
        #expect(settings.network.offlineMode && !settings.network.marketData && settings.network.exchangeRates)
        #expect(settings.network.priceRefresh == .daily && settings.updateCheck == .daily)
        #expect(!settings.showsAssetLogos && !settings.checksForUpdatesAutomatically)
        #expect(NativeAppSettings.migrate(.object(["updateCheck": .string("manual")])).checksForUpdatesAutomatically == false)
    }

    @Test func resetPreferencesKeepsThePrivacyChoices() {
        let current = TaxValue.object([
            "offlineMode": .bool(true), "updateCheck": .string("manual"), "adminMode": .bool(true),
        ])
        let reset = NativeSettingsDefaults.resetApp(keepingPrivacyOf: current)
        #expect(reset["offlineMode"] == .bool(true) && reset["updateCheck"] == .string("manual"))
        #expect(reset["adminMode"] == .bool(false) && reset["networkMarketData"] == .bool(true))
    }

    @Test func numberFormatsUseTheWebLocales() {
        #expect(NumberFormat.eu.locale.identifier == "de_DE")
        #expect(NumberFormat.us.locale.identifier == "en_US")
        #expect(NumberFormat.ch.locale.identifier == "de_CH")
        #expect(NumberFormat.in.locale.identifier == "en_IN")
    }
}

@Suite struct ThemeSelectionTests {
    @Test func theVariantIsTheOneWhoseSurfaceAndTextMatch() {
        // themes.ts nord dark `--background` and `--foreground`; the primary differs with the
        // macOS accent colour on, so it does not take part.
        let splash = SplashTheme(
            mode: .dark, background: "1 2% 3%", foreground: "4 5% 6%", surface: "220 16% 22%", text: "218 27% 94%")
        let selection = ThemeSelection.resolve(splashTheme: splash, systemIsDark: false)
        #expect(selection.appearance == .dark)
        #expect(selection.variant == .nord)
    }

    @Test func withoutAPersistedThemeTheSystemAppearanceApplies() {
        #expect(ThemeSelection.resolve(splashTheme: nil, systemIsDark: true) == ThemeSelection(appearance: .dark))
        #expect(ThemeSelection.resolve(splashTheme: nil, systemIsDark: false) == ThemeSelection(appearance: .light))
    }

    @Test func gainAndLossFollowTheColorblindSkin() {
        var selection = ThemeSelection(appearance: .light)
        // tokens.css `:root` and skin-v2.css `:root.skin-v2`.
        #expect(selection.gain == HSLColor(hue: 36, saturation: 74, lightness: 33))
        selection.colorblindGainLoss = true
        // Darkened from 30 % to 27 % for 4.5:1 text contrast (frontend audit 2026-12-12, #3).
        #expect(selection.gain == HSLColor(hue: 162, saturation: 84, lightness: 27))
        #expect(selection.loss == selection.palette.colorblindLoss)
    }

    /// Frontend audit 2026-12-12, #5: control edges reach 3:1 on the card, and no darker than needed.
    @Test(arguments: ThemeVariant.allCases)
    func controlBoundariesMeetNonTextContrast(_ variant: ThemeVariant) {
        for appearance in [ThemeAppearance.light, .dark] {
            let palette = DesignTokens.palette(variant, appearance)
            let alpha = palette.controlBoundaryAlpha
            #expect(alpha > 0 && alpha < 1, "\(variant) \(appearance)")
            #expect(ThemeContrast.ratio(palette.foreground, palette.card) >= 3, "\(variant) \(appearance)")
        }
    }

    @Test(arguments: ThemeVariant.allCases)
    func secondaryTextRemainsReadableAcrossSurfaces(_ variant: ThemeVariant) {
        for appearance in ThemeAppearance.allCases {
            let palette = DesignTokens.palette(variant, appearance)
            for surface in [palette.background, palette.card, palette.popover, palette.muted] {
                let required = ThemeContrast.minimumAlpha(palette.foreground, over: surface, target: 4.5)
                #expect(palette.labelSecondaryAlpha >= required, "\(variant) \(appearance) \(surface)")
            }
        }
    }

    @Test func defaultLightControlEdgeIsHalfTheLabelColour() {
        // sRGB blend of the label colour over the white card: 0.46 is the first hundredth at 3:1.
        #expect(DesignTokens.palette(.default, .light).controlBoundaryAlpha == 0.46)
    }

    /// Frontend audit 2026-12-12, #3: every gain and loss colour, with and without the colourblind
    /// skin, reads at 4.5:1 or more on its palette's card and page background.
    @Test(arguments: ThemeVariant.allCases)
    func gainAndLossColoursMeetTextContrast(_ variant: ThemeVariant) {
        func luminance(_ color: HSLColor) -> Double {
            func linear(_ value: Double) -> Double {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let rgb = color.rgb
            return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
        }
        func contrast(_ first: HSLColor, _ second: HSLColor) -> Double {
            let (a, b) = (luminance(first), luminance(second))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        for appearance in [ThemeAppearance.light, .dark] {
            let palette = DesignTokens.palette(variant, appearance)
            for color in [palette.gain, palette.loss, palette.colorblindGain, palette.colorblindLoss] {
                for surface in [palette.card, palette.background] {
                    #expect(contrast(color, surface) >= 4.5, "\(variant) \(appearance) \(color) on \(surface)")
                }
            }
        }
    }

    @Test func todaysColoursAreKept() {
        // tokens.css `:root` and `.dark` backgrounds, which the launch view and window use too.
        #expect(DesignTokens.palette(.default, .light).background == HSLColor(hue: 40, saturation: 36, lightness: 96))
        #expect(DesignTokens.palette(.default, .light).foreground == HSLColor(hue: 200, saturation: 20, lightness: 9))
        for variant in ThemeVariant.allCases {
            #expect(DesignTokens.palette(variant, .light) != DesignTokens.palette(variant, .dark), "\(variant)")
        }
        #expect(ThemeVariant(rawValue: "high-contrast") == .highContrast)
    }
}

@Suite struct NativeScreenTests {
    @Test func theAdminScreensAreBehindTheAdminGateAndPlannedIsNot() {
        #expect(NativeScreen.screen(forPath: "/") == .home)
        #expect(!NativeScreen.home.requiresAdmin)
        #expect(NativeScreen.screen(forPath: "/statistics") == .statistics)
        #expect(!NativeScreen.statistics.requiresAdmin)
        #expect(NativeScreen.screen(forPath: "/admin/exchange-rates") == .exchangeRates)
        #expect(NativeScreen.screen(forPath: "/admin/exchange-rates/x") == nil)
        #expect(NativeScreen.exchangeRates.requiresAdmin)
        #expect(NativeScreen.screen(forPath: "/admin") == .adminOverview)
        #expect(NativeScreen.screen(forPath: "/admin/providers") == .providerHealth)
        #expect(NativeScreen.screen(forPath: "/admin/endpoints") == .endpointLiveness)
        #expect(NativeScreen.screen(forPath: "/admin/db") == .databaseMaintenance)
        #expect(
            NativeScreen.screen(forPath: "/admin/db/transactions") == NativeScreen.tableEditor(table: "transactions"))
        let adminScreens: [NativeScreen] = [
            .adminOverview, .databaseMaintenance, .providerHealth, .endpointLiveness, .exchangeRates,
        ]
        #expect(NativeScreen.fixedScreens.filter(\.requiresAdmin) == adminScreens)
        #expect(NativeScreen.fixedScreens.filter { !adminScreens.contains($0) }.allSatisfy { !$0.requiresAdmin })
        #expect(NativeScreen.tableEditor(table: "x").requiresAdmin)
        #expect(NativeScreen.screen(forPath: "/planned") == .plannedPayments)
        #expect(!NativeScreen.plannedPayments.requiresAdmin)
        #expect(NativeScreen.screen(forPath: "/planned/x") == nil)
        #expect(NativeScreen.screen(forPath: "/transactions") == .transactions)
        #expect(!NativeScreen.transactions.requiresAdmin)
        #expect(NativeScreen.screen(forPath: "/owes") == .owes)
        #expect(!NativeScreen.owes.requiresAdmin)
    }
}

@Suite struct NavigationRegistryTests {
    @Test func theAdminSectionShowsOnlyInAdminMode() {
        #expect(!NavigationRegistry.visibleSections(adminMode: false).contains { $0.id == .admin })
        #expect(NavigationRegistry.visibleSections(adminMode: true).last?.id == .admin)
        #expect(NavigationRegistry.sections.map(\.id) == [.top, .money, .wealth, .research])
    }

    @Test func everyItemHasASymbolAndAUniqueURL() {
        let items = NavigationRegistry.allItems
        #expect(Set(items.map(\.url)).count == items.count)
        #expect(items.allSatisfy { !$0.symbol.isEmpty && $0.titleKey.hasPrefix("nav.") })
        #expect(NavigationRegistry.adminSection.items.contains { $0.url == NativeScreen.exchangeRates.path })
    }

    @Test func matchingPrefersTheLongestURLAndTheRootOnlyExactly() {
        #expect(NavigationRegistry.matchItem(path: "/")?.url == "/")
        #expect(NavigationRegistry.matchItem(path: "/portfolio/stocks/AAPL")?.url == "/portfolio/stocks")
        #expect(NavigationRegistry.matchItem(path: "/portfolio")?.url == "/portfolio")
        #expect(NavigationRegistry.matchItem(path: "/nowhere") == nil)
        #expect(NavigationRegistry.matchSection(path: "/admin/exchange-rates") == .admin)
        #expect(NavigationRegistry.matchSection(path: "/research/markets") == .research)
    }

    @Test func exactItemsAreActiveOnlyOnTheirOwnPath() throws {
        let portfolio = try #require(NavigationRegistry.allItems.first { $0.url == "/portfolio" })
        #expect(portfolio.exact)
        #expect(portfolio.isActive(path: "/portfolio"))
        #expect(!portfolio.isActive(path: "/portfolio/stocks"))
    }
}

@Suite struct NativeShortcutsTests {
    let start = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test func goToSequencesNavigateWithinTheWindow() {
        var shortcuts = NativeShortcuts()
        #expect(shortcuts.handle(key: "g", path: "/admin/exchange-rates", now: start) == .consumed)
        #expect(shortcuts.handle(key: "h", path: "/admin/exchange-rates", now: start + 0.5) == .navigate("/"))
        #expect(shortcuts.handle(key: "g", path: "/", now: start + 1) == .consumed)
        #expect(shortcuts.handle(key: "t", path: "/", now: start + 2) == .ignored)
    }

    @Test func modifiersDisarmAndCommandKOpensThePalette() {
        var shortcuts = NativeShortcuts()
        _ = shortcuts.handle(key: "g", path: "/", now: start)
        #expect(shortcuts.handle(key: "k", command: true, path: "/", now: start) == .openPalette)
        #expect(shortcuts.handle(key: "t", path: "/", now: start) == .ignored)
        #expect(shortcuts.handle(key: "K", control: true, path: "/", now: start) == .openPalette)
        #expect(shortcuts.handle(key: "x", command: true, path: "/", now: start) == .ignored)
    }

    @Test func commandBTogglesTheSidebarLikeTheShadcnSidebar() {
        var shortcuts = NativeShortcuts()
        #expect(shortcuts.handle(key: "b", command: true, path: "/", now: start) == .toggleSidebar)
        #expect(shortcuts.handle(key: "B", control: true, path: "/", now: start) == .toggleSidebar)
        #expect(shortcuts.handle(key: "b", command: true, shift: true, path: "/", now: start) == .ignored)
        #expect(shortcuts.handle(key: "b", path: "/", now: start) == .ignored)
    }

    @Test func singleKeyShortcuts() {
        var shortcuts = NativeShortcuts()
        #expect(shortcuts.handle(key: "n", path: "/", now: start) == .navigate("/transactions?new=1"))
        #expect(shortcuts.handle(key: "?", shift: true, path: "/", now: start) == .openShortcuts)
        #expect(shortcuts.handle(key: "]", path: "/admin/exchange-rates", now: start) == .navigate("/portfolio"))
        #expect(shortcuts.handle(key: "[", path: "/admin/exchange-rates", now: start) == .navigate("/research"))
        #expect(shortcuts.handle(key: "]", path: "/research/markets", now: start) == .navigate("/"))
        #expect(shortcuts.handle(key: "q", path: "/", now: start) == .ignored)
    }

    @Test func typingKeepsSingleKeysInertButNotCommandShortcuts() {
        var shortcuts = NativeShortcuts()
        _ = shortcuts.handle(key: "g", path: "/", now: start)
        for key in ["h", "n", "?", "[", "]", "g"] {
            #expect(shortcuts.handle(key: key, path: "/", typing: true, now: start) == .ignored)
        }
        #expect(shortcuts.handle(key: "h", path: "/", now: start) == .ignored)
        #expect(shortcuts.handle(key: "k", command: true, path: "/", typing: true, now: start) == .openPalette)
        #expect(shortcuts.handle(key: "b", command: true, path: "/", typing: true, now: start) == .toggleSidebar)
    }

    @Test func goToRoutesFollowTheShortcutKeys() {
        let routes = NativeShortcuts.goToRoutes
        #expect(routes.first { $0.key == "t" }?.url == "/transactions")
        #expect(Set(routes.map(\.key)).count == routes.count)
    }
}
