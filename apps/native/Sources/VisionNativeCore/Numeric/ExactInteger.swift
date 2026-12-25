/// An arbitrary-precision signed integer: the coefficient of an exact decimal (ADR-270), in
/// place of the JavaScript `BigInt` that `numeric.ts` uses. No dependency. A value of up to 37
/// digits is one 128-bit integer, which covers every stored amount, price and rate, their
/// products and the 30 digits computed money keeps; a larger one is base-10⁹ limbs, so decimal
/// text, digit counts and powers of ten stay cheap. Division truncates toward zero and the
/// remainder takes the dividend's sign, as `BigInt` `/` and `%` do.
public struct ExactInteger: Sendable, Hashable, Comparable, CustomStringConvertible {
    package static let base: UInt64 = 1_000_000_000
    package static let baseDigits = 9

    /// A value has one form, so two equal values are equal field by field: `small` whenever its
    /// magnitude is below `smallLimit`.
    private enum Form {
        case small(Int128)
        /// Little-endian limbs below `base`, without high zero limbs.
        case large(limbs: [UInt32], isNegative: Bool)
    }

    /// `Form` with the 128-bit integer in two halves. A stored `Int128` aligns every value that
    /// holds one to 16 bytes, which makes an `ExactDecimal` half as large again, and unoptimized
    /// x86-64 code of Swift 6.2 crashes on passing one to a function value.
    private enum Storage: Sendable, Hashable {
        case small(high: Int64, low: UInt64)
        case large(limbs: [UInt32], isNegative: Bool)
    }

    private let storage: Storage

    private var form: Form {
        switch storage {
        case .small(let high, let low): return .small(Int128(high) << 64 | Int128(low))
        case .large(let limbs, let isNegative): return .large(limbs: limbs, isNegative: isNegative)
        }
    }

    /// The most digits a `small` value has.
    private static var smallDigits: Int { 37 }
    /// 10³⁷: the sum of two smaller values is far below `Int128.max`.
    private static var smallLimit: UInt128 { 10_000_000_000_000_000_000_000_000_000_000_000_000 }
    /// 10⁰ through 10³⁷.
    private static let powersOfTen: [Int128] = (0...smallDigits).reduce(into: []) { powers, _ in
        powers.append((powers.last.map { $0 * 10 }) ?? 1)
    }

    public static let zero = ExactInteger(small: 0)
    public static let one = ExactInteger(small: 1)

    private init(small value: Int128) {
        storage = .small(high: Int64(truncatingIfNeeded: value >> 64), low: UInt64(truncatingIfNeeded: value))
    }

    /// A 128-bit value of any size.
    package init(wide value: Int128) {
        self = value.magnitude < Self.smallLimit
            ? ExactInteger(small: value) : ExactInteger(limbs: Self.limbs(of: value.magnitude), isNegative: value < 0)
    }

    private init(large limbs: [UInt32], isNegative: Bool) {
        storage = .large(limbs: limbs, isNegative: isNegative)
    }

    package init(limbs: [UInt32], isNegative: Bool) {
        var trimmed = limbs
        while let last = trimmed.last, last == 0 { trimmed.removeLast() }
        // Four limbs are at most 36 digits; the 37th is a fifth limb below ten.
        if trimmed.count < 5 || (trimmed.count == 5 && trimmed[4] < 10) {
            var magnitude: Int128 = 0
            for limb in trimmed.reversed() { magnitude = magnitude * Int128(Self.base) + Int128(limb) }
            self.init(small: isNegative ? -magnitude : magnitude)
            return
        }
        self.init(large: trimmed, isNegative: isNegative)
    }

    public init(_ value: Int64) { self.init(small: Int128(value)) }

    public init(_ value: Int) { self.init(small: Int128(value)) }

    /// Decimal digits only (no sign, no separators); `nil` for anything else or no digits.
    public init?(decimalDigits text: Substring) {
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        self.init(validatedDigits: Array(text.utf8)[...])
    }

    /// ASCII digits a parser has already checked; zero when there are none.
    package init(validatedDigits bytes: ArraySlice<UInt8>) {
        if bytes.count <= Self.smallDigits {
            // 64 bits hold 19 digits; the wide multiplication runs once per 18.
            var value: Int128 = 0
            var part: UInt64 = 0
            var digits = 0
            for byte in bytes {
                part = part * 10 + UInt64(byte - 48)
                digits += 1
                if digits == 18 {
                    value = value * Self.powersOfTen[18] + Int128(part)
                    part = 0
                    digits = 0
                }
            }
            self.init(small: value * Self.powersOfTen[digits] + Int128(part))
            return
        }
        var limbs: [UInt32] = []
        limbs.reserveCapacity(bytes.count / Self.baseDigits + 1)
        var end = bytes.endIndex
        while end > bytes.startIndex {
            let start = max(bytes.startIndex, end - Self.baseDigits)
            var limb: UInt32 = 0
            for index in start..<end { limb = limb * 10 + UInt32(bytes[index] - 48) }
            limbs.append(limb)
            end = start
        }
        self.init(limbs: limbs, isNegative: false)
    }

    private static func limbs(of magnitude: UInt128) -> [UInt32] {
        var rest = magnitude
        var limbs: [UInt32] = []
        while rest > 0 {
            let (quotient, limb) = rest.quotientAndRemainder(dividingBy: UInt128(base))
            limbs.append(UInt32(limb))
            rest = quotient
        }
        return limbs
    }

    /// The magnitude as limbs, for the operations that leave the small range.
    private var limbs: [UInt32] {
        switch form {
        case .small(let value): return Self.limbs(of: value.magnitude)
        case .large(let limbs, _): return limbs
        }
    }

    /// Never set for zero.
    package var isNegative: Bool {
        switch form {
        case .small(let value): return value < 0
        case .large(_, let isNegative): return isNegative
        }
    }

    public var isZero: Bool {
        if case .small(let value) = form { return value == 0 }
        return false
    }
    public var signum: Int {
        switch form {
        case .small(let value): return value > 0 ? 1 : (value < 0 ? -1 : 0)
        case .large(_, let isNegative): return isNegative ? -1 : 1
        }
    }
    public var magnitude: ExactInteger { isNegative ? -self : self }

    /// Decimal digits of the magnitude (1 for zero), as `abs(n).toString().length`.
    public var digitCount: Int {
        switch form {
        case .small(let value): return Self.digitCount(of: value.magnitude)
        case .large(let limbs, _):
            return (limbs.count - 1) * Self.baseDigits + Self.digitCount(of: UInt128(limbs[limbs.count - 1]))
        }
    }

    private static func digitCount(of magnitude: UInt128) -> Int {
        // Bit length × log₁₀2 is the count or one below it.
        let bits = UInt128.bitWidth - magnitude.leadingZeroBitCount
        let estimate = (bits * 1233) >> 12
        return magnitude >= powersOfTen[estimate].magnitude ? estimate + 1 : max(1, estimate)
    }

    /// The decimal digits of the magnitude, without sign.
    public var magnitudeDigits: String {
        switch form {
        case .small(let value):
            // The 64-bit text is much cheaper than the 128-bit one, and two of them hold any small value.
            if let short = UInt64(exactly: value.magnitude) { return String(short) }
            let unit = Self.powersOfTen[18].magnitude
            let (high, low) = value.magnitude.quotientAndRemainder(dividingBy: unit)
            // The leading one keeps the low part's zeros.
            return String(UInt64(high)) + String(UInt64(unit + low)).dropFirst()
        case .large(let limbs, _):
            var digits = Array(repeating: UInt8(ascii: "0"), count: digitCount)
            var end = digits.count
            for limb in limbs {
                Self.write(limb, into: &digits, endingAt: end)
                end -= Self.baseDigits
            }
            return String(decoding: digits, as: UTF8.self)
        }
    }

    /// The value divided by 10^scale, as decimal text with exactly `scale` decimals.
    package func decimalText(scale: Int) -> String {
        if case .small(let value) = form, let magnitude = UInt64(exactly: value.magnitude), scale < 19 {
            var text = value < 0 ? "-" : ""
            let unit = UInt64(Self.powersOfTen[scale])
            let (whole, fraction) = magnitude.quotientAndRemainder(dividingBy: unit)
            text += String(whole)
            guard scale > 0 else { return text }
            text += "."
            // The leading one keeps the fraction's zeros.
            text += String(unit + fraction).dropFirst()
            return text
        }
        let digits = magnitudeDigits
        let sign = isNegative ? "-" : ""
        if scale == 0 { return sign + digits }
        let padded = digits.count < scale + 1 ? String(repeating: "0", count: scale + 1 - digits.count) + digits : digits
        let split = padded.index(padded.endIndex, offsetBy: -scale)
        return sign + String(padded[..<split]) + "." + String(padded[split...])
    }

    /// Writes a limb's digits right-aligned before `end`, over zeros.
    private static func write(_ limb: UInt32, into digits: inout [UInt8], endingAt end: Int) {
        var rest = limb
        var index = end
        while rest > 0 {
            index -= 1
            digits[index] = UInt8(ascii: "0") + UInt8(rest % 10)
            rest /= 10
        }
    }

    /// The zeros the decimal digits end with; none for zero.
    package var trailingZeroDigits: Int {
        switch form {
        case .small(let value):
            guard value != 0 else { return 0 }
            guard var rest = UInt64(exactly: value.magnitude) else {
                // Only the low digits decide; the high ones follow when those are all zero.
                let (high, low) = value.magnitude.quotientAndRemainder(dividingBy: Self.powersOfTen[18].magnitude)
                return low == 0 ? 18 + ExactInteger(small: Int128(high)).trailingZeroDigits
                    : ExactInteger(small: Int128(low)).trailingZeroDigits
            }
            var zeros = 0
            while rest.isMultiple(of: 10) {
                rest /= 10
                zeros += 1
            }
            return zeros
        case .large(let limbs, _):
            var zeros = 0
            for limb in limbs {
                guard limb == 0 else {
                    var rest = limb
                    while rest % 10 == 0 {
                        rest /= 10
                        zeros += 1
                    }
                    return zeros
                }
                zeros += Self.baseDigits
            }
            return 0
        }
    }

    /// The decimal digit of the magnitude with `position` digits below it.
    package func digit(at position: Int) -> UInt32 {
        switch form {
        case .small(let value):
            guard position < Self.smallDigits else { return 0 }
            return UInt32(value.magnitude / Self.powersOfTen[position].magnitude % 10)
        case .large(let limbs, _):
            let index = position / Self.baseDigits
            guard index < limbs.count else { return 0 }
            return limbs[index] / Self.smallPowers[position % Self.baseDigits] % 10
        }
    }

    /// Whether the magnitude is odd (the base is even, so the low limb decides).
    package var isOdd: Bool {
        switch form {
        case .small(let value): return !value.isMultiple(of: 2)
        case .large(let limbs, _): return !limbs[0].isMultiple(of: 2)
        }
    }

    public var description: String { isNegative ? "-" + magnitudeDigits : magnitudeDigits }

    /// The value when it fits an `Int64`.
    public var int64Value: Int64? {
        guard case .small(let value) = form else { return nil }
        return Int64(exactly: value)
    }

    /// The remainder of the magnitude by a small positive divisor.
    package func magnitudeRemainder(dividingBy divisor: UInt32) -> UInt32 {
        switch form {
        case .small(let value): return UInt32(value.magnitude % UInt128(divisor))
        case .large(let limbs, _):
            var remainder: UInt64 = 0
            for limb in limbs.reversed() { remainder = (remainder * Self.base + UInt64(limb)) % UInt64(divisor) }
            return UInt32(remainder)
        }
    }

    // MARK: Powers of ten

    private static let smallPowers: [UInt32] = [1, 10, 100, 1000, 10_000, 100_000, 1_000_000, 10_000_000, 100_000_000]

    public static func pow10(_ exponent: Int) -> ExactInteger {
        precondition(exponent >= 0, "negative power of ten: \(exponent)")
        return exponent < smallDigits ? ExactInteger(small: powersOfTen[exponent]) : ExactInteger.one.timesPow10(exponent)
    }

    /// `self * 10^exponent` for `exponent >= 0`.
    public func timesPow10(_ exponent: Int) -> ExactInteger {
        precondition(exponent >= 0, "negative power of ten: \(exponent)")
        if exponent == 0 || isZero { return self }
        if case .small(let value) = form, exponent < Self.smallDigits {
            let (product, overflow) = value.multipliedReportingOverflow(by: Self.powersOfTen[exponent])
            if !overflow { return ExactInteger(wide: product) }
        }
        let limbs = limbs
        let wholeLimbs = exponent / Self.baseDigits
        let factor = UInt64(Self.smallPowers[exponent % Self.baseDigits])
        var shifted: [UInt32] = []
        shifted.reserveCapacity(wholeLimbs + limbs.count + 1)
        for _ in 0..<wholeLimbs { shifted.append(0) }
        var carry: UInt64 = 0
        for limb in limbs {
            let total = UInt64(limb) * factor + carry
            shifted.append(UInt32(total % Self.base))
            carry = total / Self.base
        }
        if carry > 0 { shifted.append(UInt32(carry)) }
        return ExactInteger(limbs: shifted, isNegative: isNegative)
    }

    /// `self / 10^exponent`, truncated toward zero.
    package func droppingDigits(_ exponent: Int) -> ExactInteger {
        precondition(exponent >= 0, "negative power of ten: \(exponent)")
        guard exponent > 0 else { return self }
        switch form {
        case .small(let value):
            return exponent < Self.smallDigits ? ExactInteger(small: value / Self.powersOfTen[exponent]) : .zero
        case .large(let limbs, let isNegative):
            let wholeLimbs = exponent / Self.baseDigits
            guard wholeLimbs < limbs.count else { return .zero }
            let divisor = UInt64(Self.smallPowers[exponent % Self.baseDigits])
            var kept = Array(limbs[wholeLimbs...])
            var remainder: UInt64 = 0
            for index in kept.indices.reversed() {
                let current = remainder * Self.base + UInt64(kept[index])
                kept[index] = UInt32(current / divisor)
                remainder = current % divisor
            }
            return ExactInteger(limbs: kept, isNegative: isNegative)
        }
    }

    // MARK: Arithmetic

    public static prefix func - (value: ExactInteger) -> ExactInteger {
        switch value.form {
        case .small(let number): return ExactInteger(small: -number)
        case .large(let limbs, let isNegative): return ExactInteger(limbs: limbs, isNegative: !isNegative)
        }
    }

    public static func + (lhs: ExactInteger, rhs: ExactInteger) -> ExactInteger {
        if case .small(let a) = lhs.form, case .small(let b) = rhs.form { return ExactInteger(wide: a + b) }
        let left = lhs.limbs
        let right = rhs.limbs
        if lhs.isNegative == rhs.isNegative {
            return ExactInteger(limbs: addMagnitudes(left, right), isNegative: lhs.isNegative)
        }
        switch compareMagnitudes(left, right) {
        case 0: return .zero
        case 1: return ExactInteger(limbs: subtractMagnitudes(left, right), isNegative: lhs.isNegative)
        default: return ExactInteger(limbs: subtractMagnitudes(right, left), isNegative: rhs.isNegative)
        }
    }

    public static func - (lhs: ExactInteger, rhs: ExactInteger) -> ExactInteger { lhs + -rhs }

    public static func * (lhs: ExactInteger, rhs: ExactInteger) -> ExactInteger {
        if case .small(let a) = lhs.form, case .small(let b) = rhs.form {
            let (product, overflow) = a.multipliedReportingOverflow(by: b)
            if !overflow { return ExactInteger(wide: product) }
        }
        if lhs.isZero || rhs.isZero { return .zero }
        let a = lhs.limbs
        let b = rhs.limbs
        var result = Array(repeating: UInt64(0), count: a.count + b.count)
        for i in 0..<a.count {
            var carry: UInt64 = 0
            let x = UInt64(a[i])
            if x == 0 { continue }
            for j in 0..<b.count {
                let total = result[i + j] + x * UInt64(b[j]) + carry
                result[i + j] = total % base
                carry = total / base
            }
            var k = i + b.count
            while carry > 0 {
                let total = result[k] + carry
                result[k] = total % base
                carry = total / base
                k += 1
            }
        }
        return ExactInteger(limbs: result.map { UInt32($0) }, isNegative: lhs.isNegative != rhs.isNegative)
    }

    /// Truncating division: the quotient rounds toward zero, the remainder has the dividend's sign.
    public func quotientAndRemainder(dividingBy divisor: ExactInteger) -> (quotient: ExactInteger, remainder: ExactInteger) {
        precondition(!divisor.isZero, "division by zero")
        if case .small(let a) = form, case .small(let b) = divisor.form {
            let (quotient, remainder) = a.quotientAndRemainder(dividingBy: b)
            return (ExactInteger(small: quotient), ExactInteger(small: remainder))
        }
        let limbs = limbs
        let divisorLimbs = divisor.limbs
        if Self.compareMagnitudes(limbs, divisorLimbs) < 0 { return (.zero, self) }
        let quotient: [UInt32]
        let remainder: [UInt32]
        if divisorLimbs.count == 1 {
            let result = Self.divideMagnitude(limbs, by: divisorLimbs[0])
            quotient = result.quotient
            remainder = result.remainder == 0 ? [] : [result.remainder]
        } else {
            (quotient, remainder) = Self.longDivide(limbs, divisorLimbs)
        }
        return (
            ExactInteger(limbs: quotient, isNegative: isNegative != divisor.isNegative),
            ExactInteger(limbs: remainder, isNegative: isNegative)
        )
    }

    public static func / (lhs: ExactInteger, rhs: ExactInteger) -> ExactInteger {
        lhs.quotientAndRemainder(dividingBy: rhs).quotient
    }

    public static func % (lhs: ExactInteger, rhs: ExactInteger) -> ExactInteger {
        lhs.quotientAndRemainder(dividingBy: rhs).remainder
    }

    public static func < (lhs: ExactInteger, rhs: ExactInteger) -> Bool {
        if case .small(let a) = lhs.form, case .small(let b) = rhs.form { return a < b }
        if lhs.isNegative != rhs.isNegative { return lhs.isNegative }
        let order = compareMagnitudes(lhs.limbs, rhs.limbs)
        return lhs.isNegative ? order > 0 : order < 0
    }

    // MARK: Magnitudes

    package static func compareMagnitudes(_ a: [UInt32], _ b: [UInt32]) -> Int {
        if a.count != b.count { return a.count < b.count ? -1 : 1 }
        var index = a.count - 1
        while index >= 0 {
            if a[index] != b[index] { return a[index] < b[index] ? -1 : 1 }
            index -= 1
        }
        return 0
    }

    private static func addMagnitudes(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        let (long, short) = a.count >= b.count ? (a, b) : (b, a)
        var result: [UInt32] = []
        result.reserveCapacity(long.count + 1)
        var carry: UInt64 = 0
        for index in 0..<long.count {
            let total = UInt64(long[index]) + (index < short.count ? UInt64(short[index]) : 0) + carry
            result.append(UInt32(total % base))
            carry = total / base
        }
        if carry > 0 { result.append(UInt32(carry)) }
        return result
    }

    /// `a - b` for `a >= b`.
    private static func subtractMagnitudes(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(a.count)
        var borrow: Int64 = 0
        for index in 0..<a.count {
            var difference = Int64(a[index]) - (index < b.count ? Int64(b[index]) : 0) - borrow
            if difference < 0 {
                difference += Int64(base)
                borrow = 1
            } else {
                borrow = 0
            }
            result.append(UInt32(difference))
        }
        return result
    }

    private static func multiplyMagnitude(_ a: [UInt32], by factor: UInt32) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(a.count + 1)
        var carry: UInt64 = 0
        for limb in a {
            let total = UInt64(limb) * UInt64(factor) + carry
            result.append(UInt32(total % base))
            carry = total / base
        }
        while carry > 0 {
            result.append(UInt32(carry % base))
            carry /= base
        }
        return result
    }

    private static func divideMagnitude(_ a: [UInt32], by divisor: UInt32) -> (quotient: [UInt32], remainder: UInt32) {
        var quotient = Array(repeating: UInt32(0), count: a.count)
        var remainder: UInt64 = 0
        var index = a.count - 1
        while index >= 0 {
            let current = remainder * base + UInt64(a[index])
            quotient[index] = UInt32(current / UInt64(divisor))
            remainder = current % UInt64(divisor)
            index -= 1
        }
        return (quotient, UInt32(remainder))
    }

    /// Knuth's algorithm D in base 10⁹, for a divisor of two or more limbs and `u >= v`.
    private static func longDivide(_ u: [UInt32], _ v: [UInt32]) -> (quotient: [UInt32], remainder: [UInt32]) {
        let n = v.count
        let m = u.count - n
        // Normalise so the divisor's top limb is at least base / 2.
        let factor = UInt32(base / (UInt64(v[n - 1]) + 1))
        var un = multiplyMagnitude(u, by: factor)
        if un.count == u.count { un.append(0) }
        var vn = multiplyMagnitude(v, by: factor)
        while vn.count > n { vn.removeLast() }
        let top = UInt64(vn[n - 1])
        let second = UInt64(vn[n - 2])
        var quotient = Array(repeating: UInt32(0), count: m + 1)
        var j = m
        while j >= 0 {
            let numerator = UInt64(un[j + n]) * base + UInt64(un[j + n - 1])
            var qhat = numerator / top
            var rhat = numerator % top
            while qhat >= base || qhat * second > rhat * base + UInt64(un[j + n - 2]) {
                qhat -= 1
                rhat += top
                if rhat >= base { break }
            }
            // un[j...j+n] -= qhat * vn
            var borrow: Int64 = 0
            var carry: UInt64 = 0
            for i in 0..<n {
                let product = qhat * UInt64(vn[i]) + carry
                carry = product / base
                var difference = Int64(un[i + j]) - Int64(product % base) - borrow
                if difference < 0 {
                    difference += Int64(base)
                    borrow = 1
                } else {
                    borrow = 0
                }
                un[i + j] = UInt32(difference)
            }
            var difference = Int64(un[j + n]) - Int64(carry) - borrow
            if difference < 0 {
                // qhat was one too large: add the divisor back.
                difference += Int64(base)
                un[j + n] = UInt32(difference)
                qhat -= 1
                var addCarry: UInt64 = 0
                for i in 0..<n {
                    let total = UInt64(un[i + j]) + UInt64(vn[i]) + addCarry
                    un[i + j] = UInt32(total % base)
                    addCarry = total / base
                }
                un[j + n] = UInt32((UInt64(un[j + n]) + addCarry) % base)
            } else {
                un[j + n] = UInt32(difference)
            }
            quotient[j] = UInt32(qhat)
            j -= 1
        }
        let remainder = divideMagnitude(Array(un[0..<n]), by: factor).quotient
        return (quotient, remainder)
    }
}
