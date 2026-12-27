import Testing
import VisionNativeCore

/// `DropShadows` (VisionNativeUI) draws one or two shadows.
@Suite struct DesignTokensShadowTests {
    @Test func everyElevationAndGlassHasOneOrTwoDropShadows() {
        let elevations = [
            DesignTokens.Elevation.level1, DesignTokens.Elevation.level2, DesignTokens.Elevation.level3,
            DesignTokens.Elevation.level4,
        ]
        let glass: [GlassMaterialSpec] = [.thin, .regular, .thick, .chrome, .elevated]
        for isDark in [false, true] {
            let recipes = elevations.map { $0.value(isDark: isDark) } + glass.map { $0.appearance(isDark: isDark).shadows }
            for layers in recipes {
                #expect((1...2).contains(layers.filter { !$0.inset }.count))
            }
        }
    }
}
