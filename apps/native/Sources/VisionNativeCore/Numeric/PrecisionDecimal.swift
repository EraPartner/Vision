import Foundation

/// Text that is not a finite decimal number. The description is the recorded wire message.
package struct PrecisionDecimalError: Error, Equatable, Sendable, CustomStringConvertible {
    package let input: String
    package init(input: String) { self.input = input }
    package var description: String { "[DecimalError] Invalid argument: \(input)" }
}

/// Decimal arithmetic at 30 significant digits with half-even rounding: the money and
/// formula arithmetic of the services and the analysis formula engine (ADR-270, ADR-277).
/// The persistence layer's `ExactDecimal` is the stored NUMERIC value and rounds differently;
/// a service that compares or prints computed amounts uses this type.
///
/// A value is `coefficient × 10^exponent` without trailing zeros. The constructor keeps every
/// digit; `plus`, `minus`, `times` and `dividedBy` round the result to 30 significant digits.
/// Only finite values exist: text that reads as not-a-number or an infinity is reported by
/// `parse` and refused by `init`. The sign of zero is not kept.
package struct PrecisionDecimal: Sendable, Hashable, CustomStringConvertible {
    package enum Rounding: Sendable {
        /// `Decimal.ROUND_HALF_EVEN`, the module default.
        case halfEven
        /// `Decimal.ROUND_HALF_UP`: ties away from zero.
        case halfUp
    }

    package static let precision = 30
    /// 2^53: every whole number up to it is a double.
    private static let exactDoubleLimit: UInt = 9_007_199_254_740_992
    /// The powers of ten that are doubles exactly.
    private static let exactPowers: [Double] = [
        1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19,
        1e20, 1e21, 1e22,
    ]
    package static let zero = PrecisionDecimal(normalizing: .zero, exponent: 0)
    package static let one = PrecisionDecimal(normalizing: .one, exponent: 0)

    package let coefficient: ExactInteger
    package let exponent: Int

    package init(normalizing coefficient: ExactInteger, exponent: Int) {
        guard !coefficient.isZero else {
            self.coefficient = .zero
            self.exponent = 0
            return
        }
        let trailing = coefficient.trailingZeroDigits
        self.coefficient = trailing == 0 ? coefficient : coefficient.droppingDigits(trailing)
        self.exponent = exponent + trailing
    }

    package init(_ value: Int) {
        self.init(normalizing: ExactInteger(value), exponent: 0)
    }

    /// `new Decimal(text)` for text that holds a finite value; see `parse` for the grammar.
    package init(_ text: String) throws {
        guard case .finite(let value) = Self.parse(text) else { throw PrecisionDecimalError(input: text) }
        self = value
    }

    /// `new Decimal(number)`: the digits of JavaScript's `String(number)`.
    package init(_ number: Double) throws {
        guard number.isFinite else { throw PrecisionDecimalError(input: JavaScriptNumberText.string(number)) }
        if let whole = Int(exactly: number), whole.magnitude <= Self.exactDoubleLimit {
            self.init(whole)
            return
        }
        try self.init(JavaScriptNumberText.string(number))
    }

    /// `toDecimal(value)` of `money.ts`: nullish and the empty string are zero.
    package static func from(_ text: String?) throws -> PrecisionDecimal {
        guard let text, !text.isEmpty else { return .zero }
        return try PrecisionDecimal(text)
    }

    // MARK: Rounding

    /// Drops `count` low digits of `coefficient`. `inexact` says digits beyond the
    /// coefficient were already discarded (a division remainder), so a tie is not a tie.
    private static func dropDigits(
        _ coefficient: ExactInteger, _ count: Int, _ rounding: Rounding, inexact: Bool = false
    ) -> ExactInteger {
        guard count > 0 else { return coefficient }
        let quotient = coefficient.magnitude.droppingDigits(count)
        // The first dropped digit, and whether anything follows it, place the rest against half.
        let first = coefficient.digit(at: count - 1)
        let roundUp: Bool
        if first != 5 {
            roundUp = first > 5
        } else if inexact || coefficient.trailingZeroDigits < count - 1 {
            roundUp = true
        } else {
            switch rounding {
            case .halfUp: roundUp = true
            case .halfEven: roundUp = quotient.isOdd
            }
        }
        let magnitude = roundUp ? quotient + .one : quotient
        return coefficient.signum < 0 ? -magnitude : magnitude
    }

    /// `finalise(x, precision, rounding)`: at most 30 significant digits.
    package static func finalised(_ coefficient: ExactInteger, _ exponent: Int, inexact: Bool = false) -> PrecisionDecimal {
        let excess = coefficient.isZero ? 0 : coefficient.digitCount - precision
        guard excess > 0 else { return PrecisionDecimal(normalizing: coefficient, exponent: exponent) }
        return PrecisionDecimal(
            normalizing: dropDigits(coefficient, excess, .halfEven, inexact: inexact), exponent: exponent + excess)
    }

    /// `toDecimalPlaces(places, rounding)`.
    package func toDecimalPlaces(_ places: Int, _ rounding: Rounding = .halfEven) -> PrecisionDecimal {
        let drop = -exponent - places
        guard drop > 0 else { return self }
        return PrecisionDecimal(normalizing: Self.dropDigits(coefficient, drop, rounding), exponent: -places)
    }

    // MARK: Arithmetic

    private static func aligned(_ a: PrecisionDecimal, _ b: PrecisionDecimal) -> (ExactInteger, ExactInteger, Int) {
        let exponent = Swift.min(a.exponent, b.exponent)
        return (a.coefficient.timesPow10(a.exponent - exponent), b.coefficient.timesPow10(b.exponent - exponent), exponent)
    }

    package func plus(_ other: PrecisionDecimal) -> PrecisionDecimal {
        if other.coefficient.isZero { return Self.finalised(coefficient, exponent) }
        if coefficient.isZero { return Self.finalised(other.coefficient, other.exponent) }
        let (left, right, exponent) = Self.aligned(self, other)
        return Self.finalised(left + right, exponent)
    }

    package func minus(_ other: PrecisionDecimal) -> PrecisionDecimal {
        let (left, right, exponent) = Self.aligned(self, other)
        return Self.finalised(left - right, exponent)
    }

    package func times(_ other: PrecisionDecimal) -> PrecisionDecimal {
        Self.finalised(coefficient * other.coefficient, exponent + other.exponent)
    }

    /// `dividedBy`. A zero divisor gives an infinity or `NaN` in `decimal.js`; refused here.
    package func dividedBy(_ other: PrecisionDecimal) throws -> PrecisionDecimal {
        guard !other.coefficient.isZero else { throw PrecisionDecimalError(input: "\(self) / 0") }
        // Enough quotient digits that 30 significant ones and a guard digit are exact.
        let shift = Swift.max(0, Self.precision + 2 + other.coefficient.digitCount - coefficient.digitCount)
        let (quotient, remainder) = coefficient.timesPow10(shift).quotientAndRemainder(dividingBy: other.coefficient)
        return Self.finalised(quotient, exponent - other.exponent - shift, inexact: !remainder.isZero)
    }

    package var abs: PrecisionDecimal { PrecisionDecimal(normalizing: coefficient.magnitude, exponent: exponent) }
    package var negated: PrecisionDecimal { PrecisionDecimal(normalizing: -coefficient, exponent: exponent) }
    package var isZero: Bool { coefficient.isZero }

    /// `cmp`: -1, 0 or 1.
    package func compared(to other: PrecisionDecimal) -> Int {
        let sign = coefficient.signum
        let otherSign = other.coefficient.signum
        if sign != otherSign { return sign < otherSign ? -1 : 1 }
        if sign == 0 { return 0 }
        let (left, right, _) = Self.aligned(self, other)
        return left < right ? -1 : (left == right ? 0 : 1)
    }

    package func eq(_ other: PrecisionDecimal) -> Bool { compared(to: other) == 0 }
    package func gt(_ other: PrecisionDecimal) -> Bool { compared(to: other) > 0 }
    package func gte(_ other: PrecisionDecimal) -> Bool { compared(to: other) >= 0 }
    package func lt(_ other: PrecisionDecimal) -> Bool { compared(to: other) < 0 }
    package func lte(_ other: PrecisionDecimal) -> Bool { compared(to: other) <= 0 }

    package static func max(_ a: PrecisionDecimal, _ b: PrecisionDecimal) -> PrecisionDecimal { a.gte(b) ? a : b }

    // MARK: Output

    /// `toFixed()`: plain notation with every digit and no trailing zeros.
    package var description: String {
        guard !coefficient.isZero else { return "0" }
        let digits = coefficient.magnitudeDigits
        let sign = coefficient.signum < 0 ? "-" : ""
        if exponent >= 0 { return sign + digits + String(repeating: "0", count: exponent) }
        let scale = -exponent
        let padded = digits.count <= scale ? String(repeating: "0", count: scale + 1 - digits.count) + digits : digits
        let split = padded.index(padded.endIndex, offsetBy: -scale)
        return sign + String(padded[..<split]) + "." + String(padded[split...])
    }

    package var toFixed: String { description }

    /// `toNumber()`: the nearest double.
    package var toNumber: Double {
        guard !coefficient.isZero else { return 0 }
        // Both operands are exact doubles, so the one operation rounds to the nearest double.
        if let value = coefficient.int64Value, value.magnitude <= Self.exactDoubleLimit,
            Swift.abs(exponent) < Self.exactPowers.count
        {
            let power = Self.exactPowers[Swift.abs(exponent)]
            return exponent < 0 ? Double(value) / power : Double(value) * power
        }
        let sign = coefficient.signum < 0 ? "-" : ""
        return Double("\(sign)\(coefficient.magnitudeDigits)e\(exponent)") ?? .nan
    }
}
