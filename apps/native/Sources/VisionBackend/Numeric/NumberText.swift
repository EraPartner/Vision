import Foundation
import VisionNativeCore

/// Fixed-decimal and significant-digit text of a double, and the half-up integer rounding the
/// wire contract records. Each rounds the double's exact binary value, not its shortest
/// decimal form, so the recorded corpus text is reproduced digit for digit.
extension NumberText {
    /// `String(number)`.
    static func text(_ number: Double) -> String { SQLArguments.wireText(number) }

    /// `Math.round(number)`: the nearest integer, a tie going towards positive infinity.
    static func round(_ number: Double) -> Double {
        guard number.isFinite else { return number }
        let floor = number.rounded(.down)
        return number - floor >= 0.5 ? floor + 1 : floor
    }

    private static func powerOfTwo(_ exponent: Int) -> ExactInteger {
        var result = ExactInteger.one
        var remaining = exponent
        let chunk = ExactInteger(Int64(1) << 30)
        while remaining >= 30 {
            result = result * chunk
            remaining -= 30
        }
        return result * ExactInteger(Int64(1) << Int64(remaining))
    }

    /// A positive finite double as the exact fraction `numerator / denominator`.
    private static func fraction(_ magnitude: Double) -> (numerator: ExactInteger, denominator: ExactInteger) {
        // significand is in [1, 2) with at most 52 fraction bits, so this product is an integer.
        let mantissa = ExactInteger(Int64(magnitude.significand * 4_503_599_627_370_496))
        let exponent = Int(magnitude.exponent) - 52
        return exponent >= 0 ? (mantissa * powerOfTwo(exponent), .one) : (mantissa, powerOfTwo(-exponent))
    }

    /// The integer nearest `magnitude × 10^power`, a tie going up ("pick the larger n").
    private static func scaled(_ magnitude: Double, byTenTo power: Int) -> ExactInteger {
        var (numerator, denominator) = fraction(magnitude)
        if power >= 0 { numerator = numerator.timesPow10(power) } else { denominator = denominator.timesPow10(-power) }
        let two = ExactInteger(2)
        return (numerator * two + denominator) / (denominator * two)
    }

    private static func zeros(_ count: Int) -> String { String(repeating: "0", count: Swift.max(0, count)) }

    /// `number.toFixed(digits)`, for `digits` in 0...100.
    static func toFixed(_ number: Double, _ digits: Int = 0) -> String {
        guard number.isFinite, number.magnitude < 1e21 else { return text(number) }
        guard number != 0 else { return digits > 0 ? "0." + zeros(digits) : "0" }
        var body = scaled(number.magnitude, byTenTo: digits).magnitudeDigits
        if digits > 0 {
            body = zeros(digits + 1 - body.count) + body
            let point = body.index(body.endIndex, offsetBy: -digits)
            body = body[..<point] + "." + body[point...]
        }
        return (number < 0 ? "-" : "") + body
    }
}
