import Foundation

/// Which tax year the tax screens show: a requested year is adopted when a snapshot holds it
/// or it lies within 30 years back and one year ahead of the live year.
public enum TaxYearSelection {
    public static let maximumYearsBack = 30

    /// A decoded link value must be four ASCII digits.
    public static func parse(_ raw: String?) -> Int? {
        guard let raw, raw.utf8.count == 4, raw.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(raw)
    }

    /// `fallbackYear` is the provider's already-viewed year, when there is one. A fresh
    /// provider falls back to the authoritative live profile year, rather than a local clock.
    public static func selectedYear(
        requested: Int?, liveYear: Int, snapshotYears: Set<Int>, fallbackYear: Int? = nil
    ) -> Int {
        guard let requested,
            snapshotYears.contains(requested)
                || (requested >= liveYear - maximumYearsBack && requested <= liveYear + 1)
        else { return fallbackYear ?? liveYear }
        return requested
    }
}
