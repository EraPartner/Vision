import Foundation

/// Short ASCII text of a fixed form. `String(format:)` parses its format and boxes every argument;
/// an import or a table pays that once per row or more, so these write the digits themselves.
public enum FixedText: Sendable {
    /// `YYYY-MM-DD`: the text of `%04d-%02d-%02d`.
    public static func day(_ year: Int, _ month: Int, _ day: Int) -> String {
        guard (0...9999).contains(year), (0...99).contains(month), (0...99).contains(day) else {
            return String(format: "%04ld-%02ld-%02ld", year, month, day)
        }
        return String(unsafeUninitializedCapacity: 10) { bytes in
            write(year, width: 4, to: bytes, at: 0)
            bytes[4] = UInt8(ascii: "-")
            write(month, width: 2, to: bytes, at: 5)
            bytes[7] = UInt8(ascii: "-")
            write(day, width: 2, to: bytes, at: 8)
            return 10
        }
    }

    /// `YYYY-MM`: the text of `%04d-%02d`.
    public static func month(_ year: Int, _ month: Int) -> String {
        guard (0...9999).contains(year), (0...99).contains(month) else {
            return String(format: "%04ld-%02ld", year, month)
        }
        return String(unsafeUninitializedCapacity: 7) { bytes in
            write(year, width: 4, to: bytes, at: 0)
            bytes[4] = UInt8(ascii: "-")
            write(month, width: 2, to: bytes, at: 5)
            return 7
        }
    }

    /// Two lower-case hexadecimal digits per byte, as a digest is stored.
    public static func hex(_ bytes: some Sequence<UInt8>) -> String {
        var digits: [UInt8] = []
        digits.reserveCapacity(bytes.underestimatedCount * 2)
        for byte in bytes {
            digits.append(hexDigit(byte >> 4))
            digits.append(hexDigit(byte & 0x0F))
        }
        return String(decoding: digits, as: UTF8.self)
    }

    private static func hexDigit(_ value: UInt8) -> UInt8 {
        value < 10 ? UInt8(ascii: "0") + value : UInt8(ascii: "a") + value - 10
    }

    private static func write(_ value: Int, width: Int, to bytes: UnsafeMutableBufferPointer<UInt8>, at start: Int) {  // lint:allow unsafe-pointer the buffer String hands out for its own bytes
        var rest = value
        for index in stride(from: start + width - 1, through: start, by: -1) {
            bytes[index] = UInt8(ascii: "0") + UInt8(truncatingIfNeeded: rest % 10)
            rest /= 10
        }
    }
}
