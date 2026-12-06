/// The text SQLite 3.53 stores when a double lands in a TEXT column: `vdbeMemRenderNum`'s
/// `%!.17g` over `sqlite3FpDecode` (`util.c`, `printf.c`), ported digit for digit.
///
/// The parity recorder runs Bun's bundled SQLite 3.53, which renders 2^53 as
/// "9007199254740992.0" and 1/3 as "0.33333333333333332"; an older system SQLite renders 15
/// significant digits ("9.00719925474099e+15"). Binding this text instead of the double keeps
/// the stored value independent of the SQLite the app links.
enum SQLiteRealText {
    private static let zero: Character = "0"
    private static let point: Character = "."

    /// A value bound to a column of TEXT affinity: a double becomes the text SQLite 3.53 stores
    /// for it, anything else is bound as it is.
    static func textAffinity(_ value: SQLValue) -> SQLValue {
        if case .real(let number) = value, let text = render(number) { return .text(text) }
        return value
    }

    /// `%!0.17g`, the form `quote()` and the JSON functions write: `render`, with an infinity
    /// as "9.0e+999". Nil for NaN.
    static func literal(_ value: Double) -> String? {
        if value.isInfinite { return value < 0 ? "-9.0e+999" : "9.0e+999" }
        return render(value)
    }

    /// `%!.17g` of a finite double; nil for NaN and the infinities.
    static func render(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        let decoded = decode(value)
        var out = decoded.negative ? "-" : ""
        let digits = decoded.digits
        let exponent = decoded.decimalPoint - 1
        var precision = 16
        let scientific = exponent < -4 || exponent > precision
        if !scientific { precision -= exponent }
        var e2 = scientific ? 0 : decoded.decimalPoint - 1
        var used = 0
        if e2 < 0 {
            out += "0"
        } else {
            used = min(e2 + 1, digits.count)
            out += String(digits[..<used])
            e2 -= used
            if e2 >= 0 {
                out += String(repeating: "0", count: e2 + 1)
                e2 = -1
            }
        }
        out += "."
        if e2 < -1, precision > 0 {
            let zeros = min(-1 - e2, precision)
            out += String(repeating: "0", count: zeros)
            precision -= zeros
        }
        if precision > 0 {
            let count = min(digits.count - used, precision)
            if count > 0 { out += String(digits[used..<(used + count)]) }
        }
        while out.last == zero { out.removeLast() }
        if out.last == point { out += "0" }
        if scientific {
            let magnitude = abs(exponent)
            out += "e" + (exponent < 0 ? "-" : "+") + (magnitude < 10 ? "0" : "") + String(magnitude)
        }
        return out
    }

    // MARK: - sqlite3FpDecode(iRound: 17, mxRound: 20)

    struct Decoded {
        var negative: Bool
        var digits: [Character]
        var decimalPoint: Int
    }

    static func decode(_ input: Double) -> Decoded {
        if input == 0 { return Decoded(negative: false, digits: ["0"], decimalPoint: 1) }
        let negative = input < 0
        let r = negative ? -input : input
        var v = r.bitPattern
        var e = Int((v >> 52) & 0x7ff)
        v &= 0x000f_ffff_ffff_ffff
        if e == 0 {
            let shift = v.leadingZeroBitCount
            v <<= UInt64(shift)
            e = -1074 - shift
        } else {
            v = (v << 11) | (1 << 63)
            e -= 1086
        }
        let (mantissa, exponent10) = fp2Convert10(v, e, 18)
        var z = String(mantissa).compactMap(\.wholeNumberValue)
        var n = z.count
        var decimalPoint = n + exponent10
        var rounding = 17
        if rounding < n {
            if z[15] == 9, z[14] == 9 {
                var jj = 14
                while jj > 0, z[jj - 1] == 9 { jj -= 1 }
                var v2: UInt64
                if jj == 0 {
                    v2 = 1
                } else {
                    v2 = UInt64(z[0])
                    for kk in 1..<jj { v2 = v2 * 10 + UInt64(z[kk]) }
                    v2 += 1
                }
                if r == fp10Convert2(v2, exponent10 + n - jj) { rounding = jj + 1 }
            } else if decimalPoint >= n || (z[15] == 0 && z[14] == 0 && z[13] == 0) {
                var jj = 13
                while z[jj - 1] == 0 { jj -= 1 }
                var v2 = UInt64(z[0])
                for kk in 1..<jj { v2 = v2 * 10 + UInt64(z[kk]) }
                if r == fp10Convert2(v2, exponent10 + n - jj) { rounding = jj + 1 }
            }
            n = rounding
            if z[rounding] >= 5 {
                var j = rounding - 1
                while true {
                    z[j] += 1
                    if z[j] <= 9 { break }
                    z[j] = 0
                    if j == 0 {
                        z.insert(1, at: 0)
                        n += 1
                        decimalPoint += 1
                        break
                    }
                    j -= 1
                }
            }
        }
        while z[n - 1] == 0 { n -= 1 }
        let digits = z[..<n].map { Character(Unicode.Scalar(UInt8($0) + 48)) }
        return Decoded(negative: negative, digits: digits, decimalPoint: decimalPoint)
    }

    // MARK: - Binary <-> decimal (util.c)

    static func pwr10to2(_ p: Int) -> Int { (p * 108853) >> 15 }
    static func pwr2to10(_ p: Int) -> Int { (p * 78913) >> 18 }

    /// `sqlite3Fp2Convert10`: d and p with m·2^e ≈ d·10^p, d holding at least n digits.
    static func fp2Convert10(_ m: UInt64, _ e: Int, _ n: Int) -> (UInt64, Int) {
        let p = n - 1 - pwr2to10(e + 63)
        var h = m.multipliedFullWidth(by: powerOfTen(p).high).high
        let d: UInt64
        if n == 18 {
            h >>= UInt64(-(e + pwr10to2(p) + 2))
            d = (h &+ ((h << 1) & 2)) >> 1
        } else {
            d = h >> UInt64(-(e + pwr10to2(p) + 1))
        }
        return (d, -p)
    }

    /// `sqlite3Fp10Convert2`: the double nearest d·10^p (Russ Cox's fpfmt).
    static func fp10Convert2(_ d: UInt64, _ p: Int) -> Double {
        if p < -348 { return 0 }
        if p > 347 { return .infinity }
        let b = 64 - d.leadingZeroBitCount
        let lp = pwr10to2(p)
        var e = 53 - b - lp
        if e > 1074 {
            if e >= 1130 { return 0 }
            e = 1074
        }
        let s = -(e - (64 - b) + lp + 3)
        var (pwr10h, pwr10l) = powerOfTen(p)
        if pwr10l != 0 {
            pwr10h &+= 1
            pwr10l = ~pwr10l
        }
        let x = d << UInt64(64 - b)
        let product = x.multipliedFullWidth(by: pwr10h)
        var hi = product.high
        let mid1 = UInt32(truncatingIfNeeded: product.low >> 32)
        var sticky: UInt64 = 1
        if hi & ((1 << UInt64(s)) &- 1) == 0 {
            let mid2 = UInt32(truncatingIfNeeded: x.multipliedFullWidth(by: UInt64(pwr10l) << 32).high >> 32)
            sticky = mid1 &- mid2 > 1 ? 1 : 0
            if mid1 < mid2 { hi &-= 1 }
        }
        var u = (hi >> UInt64(s)) | sticky
        if u >= (1 << 55) - 2 {
            u = (u >> 1) | (u & 1)
            e -= 1
        }
        var bits = (u + 1 + ((u >> 2) & 1)) >> 2
        if e <= -972 { return .infinity }
        if bits & (1 << 52) != 0 { bits = (bits & ~(1 << 52)) | (UInt64(1075 - e) << 52) }
        return Double(bitPattern: bits)
    }

    /// `sqlite3Multiply160`: the upper 64 bits of ((a<<32)+aLo)·b, and the 32 bits below them.
    static func multiply160(_ a: UInt64, _ aLo: UInt32, _ b: UInt64) -> (UInt64, UInt32) {
        let wide = a.multipliedFullWidth(by: b)
        let tail = UInt64(aLo).multipliedFullWidth(by: b)
        let addend = (tail.high << 32) | (tail.low >> 32)
        let (low, carry) = wide.low.addingReportingOverflow(addend)
        let high = wide.high &+ (carry ? 1 : 0)
        return (high, UInt32(truncatingIfNeeded: low >> 32))
    }

    /// `powerOfTen`: the top 64 bits of 10^p and the 32 bits after them.
    static func powerOfTen(_ p: Int) -> (high: UInt64, low: UInt32) {
        var g: Int
        var n: Int
        if p < 0 {
            if p == -1 { return (scale[13], scaleLow[13]) }
            g = p / 27
            n = p % 27
            if n != 0 {
                g -= 1
                n += 27
            }
        } else if p < 27 {
            return (base[p], 0)
        } else {
            g = p / 27
            n = p % 27
        }
        let s = scale[g + 13]
        if n == 0 { return (s, scaleLow[g + 13]) }
        var (x, low) = multiply160(s, scaleLow[g + 13], base[n])
        if x & (1 << 63) == 0 {
            x = (x << 1) | UInt64((low >> 31) & 1)
            low = (low << 1) | 1
        }
        return (x, low)
    }

    static let base: [UInt64] = [
        0x8000_0000_0000_0000, 0xa000_0000_0000_0000, 0xc800_0000_0000_0000, 0xfa00_0000_0000_0000,
        0x9c40_0000_0000_0000, 0xc350_0000_0000_0000, 0xf424_0000_0000_0000, 0x9896_8000_0000_0000,
        0xbebc_2000_0000_0000, 0xee6b_2800_0000_0000, 0x9502_f900_0000_0000, 0xba43_b740_0000_0000,
        0xe8d4_a510_0000_0000, 0x9184_e72a_0000_0000, 0xb5e6_20f4_8000_0000, 0xe35f_a931_a000_0000,
        0x8e1b_c9bf_0400_0000, 0xb1a2_bc2e_c500_0000, 0xde0b_6b3a_7640_0000, 0x8ac7_2304_89e8_0000,
        0xad78_ebc5_ac62_0000, 0xd8d7_26b7_177a_8000, 0x8786_7832_6eac_9000, 0xa968_163f_0a57_b400,
        0xd3c2_1bce_cced_a100, 0x8459_5161_4014_84a0, 0xa56f_a5b9_9019_a5c8,
    ]

    static let scale: [UInt64] = [
        0x8049_a4ac_0c58_11ae, 0xcf42_894a_5dce_35ea, 0xa76c_5823_38ed_2621, 0x873e_4f75_e222_4e68,
        0xda7f_5bf5_9096_6848, 0xb080_392c_c434_9dec, 0x8e93_8662_882a_f53e, 0xe658_29b3_046b_0afa,
        0xba12_1a46_50e4_ddeb, 0x964e_858c_91ba_2655, 0xf2d5_6790_ab41_c2a2, 0xc428_d05a_a475_1e4c,
        0x9e74_d1b7_91e0_7e48, 0xcccc_cccc_cccc_cccc, 0xcecb_8f27_f420_0f3a, 0xa70c_3c40_a64e_6c51,
        0x86f0_ac99_b4e8_dafd, 0xda01_ee64_1a70_8de9, 0xb01a_e745_b101_e9e4, 0x8e41_ade9_fbeb_c27d,
        0xe5d3_ef28_2a24_2e81, 0xb9a7_4a06_37ce_2ee1, 0x95f8_3d0a_1fb6_9cd9, 0xf24a_01a7_3cf2_dccf,
        0xc3b8_3581_09e8_4f07, 0x9e19_db92_b4e3_1ba9,
    ]

    static let scaleLow: [UInt32] = [
        0x205b_896d, 0x5206_4cad, 0xaf2a_f2b8, 0x5a77_44a7, 0xaf39_a475, 0xbd8d_794e, 0x547e_b47b,
        0x0cb4_a5a3, 0x92f3_4d62, 0x3a6a_07f9, 0xfae2_7299, 0xaa97_e14c, 0x775e_a265, 0xcccc_cccc,
        0x0000_0000, 0x9990_90b6, 0x69a0_28bb, 0xe80e_6f48, 0x5ec0_5dd0, 0x1458_8f14, 0x8f16_68c9,
        0x6d95_3e2c, 0x4abd_af10, 0xbc63_3b39, 0x0a86_2f81, 0x6c07_a2c2,
    ]
}
