import Foundation
import Testing

@testable import VisionNativeCore

/// `ExactInteger` keeps values below 10^37 in one machine integer and larger ones in limbs. The two
/// forms are one number: they must agree on both sides of the border and compare equal across it.
@Suite struct ExactIntegerTests {
    private static let border = ExactInteger.pow10(37)

    private static func number(_ text: String) -> ExactInteger {
        let negative = text.hasPrefix("-")
        let magnitude = ExactInteger(decimalDigits: Substring(text.drop { $0 == "-" })) ?? .zero
        return negative ? -magnitude : magnitude
    }

    /// Values around the border, around 64 and 128 bits, and well above.
    private static let values: [ExactInteger] = {
        let anchors = [
            ExactInteger.zero, .one, ExactInteger(Int64.max), .pow10(18), .pow10(19), .pow10(36), border,
            number("170141183460469231731687303715884105727"), .pow10(39), .pow10(60),
        ]
        let near = anchors.flatMap { [$0 - .one, $0, $0 + .one] }
        return near + near.map { -$0 }
    }()

    @Test func theFormsCrossTheBorderBothWays() {
        let nines = String(repeating: "9", count: 37)
        #expect((Self.border - .one).description == nines)
        #expect(Self.border.description == "1" + String(repeating: "0", count: 37))
        #expect(Self.border - .one == Self.number(nines) && (Self.border - .one).hashValue == Self.number(nines).hashValue)
        #expect(Self.border - Self.border == .zero && (Self.border - Self.border).signum == 0)
        #expect((-Self.border + .one).description == "-" + nines)
        #expect((Self.border * Self.border / Self.border) == Self.border)
        #expect(Self.number("0007") == ExactInteger(7) && Self.number("-0") == .zero)
        #expect(ExactInteger(decimalDigits: "12a") == nil)
    }

    @Test func arithmeticAgreesWithItsInverse() {
        for a in Self.values {
            #expect(Self.number(a.description) == a)
            #expect(a.digitCount == (a.isZero ? 1 : a.magnitudeDigits.count) || a.isZero)
            #expect(-(-a) == a && a.magnitude.signum == (a.isZero ? 0 : 1))
            for b in Self.values {
                #expect(a + b - b == a)
                #expect(a + b == b + a && a * b == b * a)
                #expect((a < b) == ((a - b).signum < 0) && (a == b) == (a - b).isZero)
                guard !b.isZero else { continue }
                let (quotient, remainder) = a.quotientAndRemainder(dividingBy: b)
                #expect(quotient * b + remainder == a)
                #expect(remainder.magnitude < b.magnitude && (remainder.isZero || remainder.signum == a.signum))
                #expect(a * b / b == a)
            }
        }
    }

    @Test func decimalTextPlacesThePoint() {
        let cases: [(String, Int, String)] = [
            ("0", 0, "0"), ("0", 4, "0.0000"), ("5", 4, "0.0005"), ("-5", 4, "-0.0005"), ("12345", 2, "123.45"),
            ("-100", 2, "-1.00"), ("99", 2, "0.99"), ("7", 0, "7"),
            ("12345678901234567890123456789012345678901", 3, "12345678901234567890123456789012345678.901"),
        ]
        for (digits, scale, text) in cases { #expect(Self.number(digits).decimalText(scale: scale) == text) }
    }
}

/// `JavaScriptNumberText` writes a double as JavaScript's `String(number)` does.
@Suite struct JavaScriptNumberTextTests {
    @Test func theFormsOfJavaScript() {
        let cases: [(Double, String)] = [
            (0, "0"), (-0.0, "0"), (1, "1"), (-1.5, "-1.5"), (0.1, "0.1"), (100, "100"), (123.45, "123.45"), (1e20, "100000000000000000000"),
            (1e21, "1e+21"), (1.5e21, "1.5e+21"), (123_456_789_012_345_680, "123456789012345680"), (0.000001, "0.000001"),
            (0.0000001, "1e-7"), (-1.25e-9, "-1.25e-9"), (5e-324, "5e-324"), (1.7976931348623157e308, "1.7976931348623157e+308"),
            (0.1 + 0.2, "0.30000000000000004"), (9_007_199_254_740_992, "9007199254740992"), (1 / 3, "0.3333333333333333"),
        ]
        for (value, text) in cases { #expect(JavaScriptNumberText.string(value) == text) }
    }

    /// The digits read back as the number, and no shorter form is padded.
    @Test func shortestDigitsReadBack() {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for _ in 0..<5_000 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            let value = Double(bitPattern: state).magnitude
            guard value.isFinite, value > 0 else { continue }
            let (digits, exponent) = JavaScriptNumberText.shortestDigits(value)
            #expect(Double("\(digits)e\(exponent)") == value)
            #expect(!digits.isMultiple(of: 10) && Double(JavaScriptNumberText.string(value)) == value)
        }
    }
}
