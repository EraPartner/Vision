import Foundation
import Testing

@testable import VisionNativeCore

/// The digits written by hand are those of the format strings they replace.
@Suite struct FixedTextTests {
    @Test func daysAndMonthsFollowTheirFormat() {
        for (year, month, day) in [
            (2026, 1, 5), (2026, 12, 31), (7, 3, 9), (0, 0, 0), (9999, 99, 99), (10_000, 1, 1), (-1, 2, 3), (2026, 100, 7),
        ] {
            #expect(FixedText.day(year, month, day) == String(format: "%04ld-%02ld-%02ld", year, month, day))
            #expect(FixedText.month(year, month) == String(format: "%04ld-%02ld", year, month))
        }
    }

    @Test func everyByteIsTwoDigits() {
        let bytes = (0...255).map { UInt8($0) }
        #expect(FixedText.hex(bytes) == bytes.map { String(format: "%02x", $0) }.joined())
        #expect(FixedText.hex([]) == "")
    }

    @Test func aLiteralIsItsExactDecimal() {
        #expect(Decimal.literal("0.005") == Decimal(5) / 1000)
        #expect(Decimal.literal("12345.678") == Decimal(12_345_678) / 1000)
        #expect(Decimal.literal("7") == 7)
        #expect(Decimal.literal("-0.25") == Decimal(-1) / 4)
        #expect(Decimal.literal("0.30").description == "0.3")
        #expect(Decimal.literal("123456789012345678901.5").description == "123456789012345678901.5")
    }

    @Test func aDayReadsBackItsText() {
        for text in ["2026-01-05", "2024-02-29", "0001-12-31"] { #expect(CalendarDay(text)?.description == text) }
        for text in ["2026-1-05", "2026-01-5x", "2026/01/05", "2026-02-29", "2026-01-055", "", "\u{0662}026-01-05"] {
            #expect(CalendarDay(text) == nil)
        }
    }
}
