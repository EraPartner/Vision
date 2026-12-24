import Foundation

/// JavaScript number text, shared by the backend's codecs and the native screens so both round
/// money through the same digits.
package enum JavaScriptNumberText {
    /// The shortest decimal digits that read back as `magnitude`, a finite value above zero:
    /// `digits × 10^exponent`, without trailing zeros.
    package static func shortestDigits(_ magnitude: Double) -> (digits: UInt64, exponent: Int) {
        // Swift's description is the shortest round-trip form: "123.45", "1.5e-07", "1e+20". It has
        // at most 17 significant digits and one padding zero, so the digits fit 64 bits.
        var digits: UInt64 = 0
        var exponent = 0
        var written = 0
        var writtenIsNegative = false
        var part = Part.whole
        for byte in magnitude.description.utf8 {
            switch byte {
            case UInt8(ascii: "."): part = .fraction
            case UInt8(ascii: "e"): part = .exponent
            case UInt8(ascii: "-"): writtenIsNegative = true
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                let digit = byte - UInt8(ascii: "0")
                if part == .exponent {
                    written = written * 10 + Int(digit)
                } else {
                    digits = digits * 10 + UInt64(digit)
                    if part == .fraction { exponent -= 1 }
                }
            default: break  // lint:allow switch-default the exponent's "+", not an enum
            }
        }
        exponent += writtenIsNegative ? -written : written
        while digits != 0, digits.isMultiple(of: 10) {
            digits /= 10
            exponent += 1
        }
        return (digits, exponent)
    }

    private enum Part { case whole, fraction, exponent }

    /// JavaScript's `String(number)` (Number::toString): the shortest round-trip digits, in
    /// plain notation from 1e-6 up to 1e21 and in exponent notation outside it.
    package static func string(_ number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number < 0 ? "-Infinity" : "Infinity" }
        if number == 0 { return "0" }
        // A safe integer's text is its digits; most numbers written are ids and counts
        // (consolidated-95 #29).
        if abs(number) <= 9_007_199_254_740_991, number.rounded(.towardZero) == number { return String(Int64(number)) }
        let (value, exponent) = shortestDigits(number.magnitude)
        // number = 0.digits × 10^n
        let digits = String(value)
        let k = digits.utf8.count
        let n = k + exponent
        var text = number < 0 ? "-" : ""
        if k <= n, n <= 21 {
            text += digits
            text += String(repeating: "0", count: n - k)
        } else if n > 0, n <= 21 {
            let point = digits.index(digits.startIndex, offsetBy: n)
            text += digits[..<point]
            text += "."
            text += digits[point...]
        } else if n > -6, n <= 0 {
            text += "0."
            text += String(repeating: "0", count: -n)
            text += digits
        } else {
            let e = n - 1
            text += digits.prefix(1)
            if k > 1 {
                text += "."
                text += digits.dropFirst()
            }
            text += e < 0 ? "e-" : "e+"
            text += String(abs(e))
        }
        return text
    }
}
