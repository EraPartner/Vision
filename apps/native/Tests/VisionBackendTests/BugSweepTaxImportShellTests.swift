import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the tax, import and shell screens where the answer comes from the backend.
@Suite struct BugSweepTaxImportShellTests {
    typealias Seed = BugSweepAccountsTests
    typealias Statistics = BugSweepStatisticsTests

    /// A21-6: the calculation carries the bracket limits of its own year.
    @Test func bracketLimitsAreThoseOfTheYear() async throws {
        let household = BugSweepTaxReportsTests.household(taxYear: 2026, [[("employee", 120_000)]])
        let database = try Seed.database([Seed.account(1), household], today: "2026-12-31")
        let locale = Locale(identifier: "en_US")
        func limits(_ year: Int) async throws -> [String?] {
            let calculation = try await Statistics.home(database).taxOverview(year: year).calculation
            return (1...4).map { calculation.bracketRange($0, locale: locale) }
        }
        #expect(
            try await limits(2026)
                == ["EUR 0 - EUR 16,720", "EUR 16,720 - EUR 29,510", "EUR 29,510 - EUR 51,070", "> EUR 51,070"])
        #expect(
            try await limits(2025)
                == ["EUR 0 - EUR 16,320", "EUR 16,320 - EUR 28,800", "EUR 28,800 - EUR 49,840", "> EUR 49,840"])
    }

    /// A23-1: an empty theme time is refused, and the next theme change is stored all the same.
    @Test func aRefusedThemeTimeDoesNotStopLaterThemeChanges() async throws {
        let (service, _, _) = try BackendSettingsServiceTests.service()
        let writer = NativeSettingsPersistence(service: service)
        _ = try await writer.readAll()
        await #expect(throws: (any Error).self) {
            try await writer.save(.themeSettings, value: .object(["schedule": .object(["lightFrom": .string("")])]))
        }
        _ = try await writer.save(.themeSettings, value: .object(["variant": .string("nord")]))
        #expect(try await service.readNativeSetting(.themeSettings).value["variant"] == .string("nord"))
    }
}
