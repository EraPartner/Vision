import Foundation
import Testing

@testable import VisionNativeCore

/// ADR-285: hidden balances and the app lock.
@MainActor @Suite struct ScreenPrivacyTests {
    @Test func hiddenBalancesMaskMoneyButNotPercentagesOrTypedAmounts() {
        let locale = Locale(identifier: "de_DE")
        let money = { VisionFormat.currency(Decimal(1234), code: .eur, locale: locale, fractionDigits: 2) }
        #expect(money().contains("1.234"))
        BalancePrivacy.$override.withValue(true) {
            #expect(money() == BalancePrivacy.mask)
            #expect(BalancePrivacy.amount("12") == BalancePrivacy.mask)
            #expect(BalancePrivacy.revealed(money).contains("1.234"))
            #expect(VisionFormat.percent(Decimal(12), digits: 0, locale: locale).contains("12"))
            #expect(
                NativePaletteCalculator.formatCurrency(5, code: .eur, locale: locale, decimals: 2).contains("5"))
        }
        #expect(BalancePrivacy.amount("12") == "12")
    }

    /// The address of a logo or a news picture names a holding, so it follows the prices switch.
    @Test func marketImagesNeedThePricesSwitch() async throws {
        let access = NetworkAccess()
        #expect(access.allowsMarketImages)
        var policy = NetworkPolicy()
        policy.marketData = false
        access.apply(policy)
        #expect(!access.allowsMarketImages)
        let request = URLRequest(url: try #require(URL(string: "https://logos.invalid/ACME.png")))
        await #expect(throws: NetworkBlockedError.self) { try await access.marketImage(for: request) }
        policy.offlineMode = true
        access.apply(policy)
        await #expect(throws: NetworkBlockedError(.offline)) { try await access.data(for: request) }
    }

    /// A kept text would otherwise show the amount again, or the dots for good.
    @Test func keptTextsFollowTheSwitch() {
        let memo = ChartDerivedMemo<Int, String>()
        let labels = ChartLabelMemo()
        func texts() -> [String] {
            [
                memo.output(for: 1) { BalancePrivacy.amount("12") },
                labels.label("a", context: "eu") { BalancePrivacy.amount("12") },
            ]
        }
        #expect(texts() == ["12", "12"])
        BalancePrivacy.$override.withValue(true) {
            #expect(texts() == [BalancePrivacy.mask, BalancePrivacy.mask])
        }
        #expect(texts() == ["12", "12"])
        #expect(texts() == ["12", "12"] && memo.builds == 3 && labels.misses == 3)
    }

    @Test func settingsReadAndKeepTheScreenPrivacyChoices() {
        #expect(!NativeAppSettings.defaults.hideBalances && NativeAppSettings.defaults.appLock == .off)
        let fields: [String: JSONValue] = ["hideBalances": .bool(true), "appLock": .string("idle5")]
        let settings = NativeAppSettings.migrate(.object(fields))
        #expect(settings.hideBalances && settings.appLock == .idle5)
        #expect(NativeAppSettings.migrate(.object(["appLock": .string("never")])).appLock == .off)
        let reset = NativeSettingsDefaults.resetApp(
            keepingPrivacyOf: .object(["hideBalances": .bool(true), "appLock": .string("idle5")]))
        #expect(reset["hideBalances"] == .bool(true) && reset["appLock"] == .string("idle5"))
    }

    @Test func theLockStartsLockedAndFollowsTheScreenAndIdleTime() {
        let lock = AppLock()
        var changes = 0
        lock.onChange = { changes += 1 }
        lock.start(mode: .off)
        lock.lock()
        lock.check(idleSeconds: 10_000)
        #expect(!lock.isLocked && changes == 0 && lock.nextCheck(idleSeconds: 0) == nil)
        // Turning it on does not lock the window in use.
        lock.apply(mode: .idle1)
        #expect(!lock.isLocked)
        #expect(lock.nextCheck(idleSeconds: 20) == 40 && lock.nextCheck(idleSeconds: 59.9) == 1)
        lock.check(idleSeconds: 59)
        #expect(!lock.isLocked)
        lock.check(idleSeconds: 60)
        #expect(lock.isLocked && changes == 1 && lock.nextCheck(idleSeconds: 60) == nil)
        lock.unlock()
        lock.apply(mode: .launch)
        lock.check(idleSeconds: 10_000)
        #expect(!lock.isLocked)
        lock.lock()
        #expect(lock.isLocked)
        lock.apply(mode: .off)
        #expect(!lock.isLocked && changes == 4)

        let launched = AppLock()
        launched.start(mode: .launch)
        #expect(launched.isLocked)
    }

    @Test func theViewMenuTogglesBalances() {
        let hide = MenuCommand.action(.toggleBalances)
        #expect(ApplicationMenu.state(of: hide, in: MenuContext(isReady: true, hidesBalances: true)).isChecked)
        #expect(!ApplicationMenu.state(of: hide, in: MenuContext()).isEnabled)
        let items = ApplicationMenu.keyEquivalents(
            ApplicationMenu.build(appName: "Vision", strings: ApplicationMenuTests.english))
        #expect(items.contains { $0.key == KeyEquivalent("h", [.command, .shift]) })
    }

    /// The menu bar and the lock screen read the app's own string table.
    @Test func theShellTableHasTheMenuAndLockTexts() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("Sources/VisionNativeUI/Resources/Strings")
        for language in [NativeLanguage.en, .nl] {
            let table = try JSONDecoder().decode(
                [String: String].self,
                from: Data(contentsOf: folder.appendingPathComponent(language.rawValue + ".json")))
            let strings = ShellStrings(language: language, table: table)
            for key in ["menu.hideBalances", "app.lockTitle", "app.lockUnlock", "app.lockReason"] {
                #expect(strings.t(key) != key, "\(language.rawValue) \(key)")
            }
        }
    }
}
