public import Foundation

extension OpenAPI.BelgianTaxHistoricalCalculation {
    /// The income limits of federal bracket `number` in this calculation's own tax table
    /// (`EUR 16,720 - EUR 29,510`); nil for a bracket the income does not reach.
    public func bracketRange(_ number: Int, locale: Locale) -> String? {
        guard let bracket = breakdown?.first(where: { $0.bracketNumber == Decimal(number) })?.bracket else {
            return nil
        }
        // `€16720 – €29510`, or `€51070+` for the highest bracket.
        let limits = bracket.split(whereSeparator: { !$0.isNumber && $0 != "." })
            .compactMap { Decimal(string: String($0)) }
            .map { "EUR " + VisionFormat.decimal($0, fractionDigits: 0, locale: locale) }
        switch limits.count {
        case 2: return limits[0] + " - " + limits[1]
        case 1: return "> " + limits[0]
        default: return nil
        }
    }
}

extension OpenAPI.BelgianTaxOverview {
    /// What the region's own factor takes off the tax beside the reductions (0.5% in Brussels),
    /// without which the rows of the income tax table do not add up. Nil where the region has none,
    /// and for a filing whose stored amounts are not those of the household result.
    public var regionalReduction: Decimal? {
        let federal = result.partners.reduce(Decimal(0)) { $0 + $1.federalPITAfterReductions }
        let before = result.partners.reduce(Decimal(0)) { $0 + $1.pitAfterExemption - $1.reductionsApplied }
        let cent = Decimal(1) / 100
        guard let shown = calculation.federalPITAfterReductions, abs(shown - federal) < cent, before - federal >= cent
        else { return nil }
        return before - federal
    }
}

extension OpenAPI.BelgianTaxHistoricalCalculation {
    /// Net professional amounts on the income lines: no part of the gross income, but of the
    /// taxable income and of what the household keeps (Astra report 1, finding 47).
    public var netProfessionalAmounts: Decimal? {
        guard let householdGrossIncome, let grossIncome else { return nil }
        let amount = householdGrossIncome - grossIncome - (spouseProfessionalIncome ?? 0)
        return amount >= Decimal(1) / 100 ? amount : nil
    }
}

/// Which tax year the tax screens show: a requested year is adopted when a snapshot holds it
/// or it lies within 30 years back and one year ahead of the live year.
public enum TaxYearSelection: Sendable {
    public static let maximumYearsBack = 30

    /// The income year running at `date`: Gregorian whatever calendar the Mac uses.
    public static func calendarYear(at date: Date) -> Int {
        NativeReportForm.gregorian().component(.year, from: date)
    }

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
