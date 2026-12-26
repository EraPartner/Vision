public import Foundation

extension Decimal {
    /// An exact decimal from a source literal, such as `Decimal.literal("0.005")`.
    ///
    /// `Decimal(0.005)` goes through `Double` and is inexact, and `Decimal(string:)` returns an
    /// optional. `StaticString` restricts the argument to literals written in the source, so a
    /// malformed one is a programming error that the first call reveals.
    public static func literal(_ text: StaticString) -> Decimal {
        if let value = plain(text.description) { return value }
        guard let value = Decimal(string: text.description, locale: Locale(identifier: "en_US_POSIX")) else {
            preconditionFailure("Invalid decimal literal \(text)")  // lint:allow fatal-error source literal, never runtime input
        }
        return value
    }

    /// Up to eighteen digits with at most one point: every literal in the source so far. A view
    /// compares each row with one, and the parser behind `Decimal(string:)` starts from a locale.
    private static func plain(_ text: String) -> Decimal? {
        var significand: Int64 = 0
        var digits = 0
        var decimals: Int?
        for byte in text.utf8 {
            switch byte {
            case 0x30...0x39:
                significand = significand * 10 + Int64(byte - 0x30)
                digits += 1
                decimals = decimals.map { $0 + 1 }
            case UInt8(ascii: ".") where decimals == nil: decimals = 0
            default: return nil  // lint:allow switch-default any other byte of the text
            }
            guard digits <= 18 else { return nil }
        }
        guard digits > 0 else { return nil }
        return Decimal(sign: .plus, exponent: -(decimals ?? 0), significand: Decimal(significand))
    }
}

extension URL {
    /// A URL from a source literal. `StaticString` restricts the argument to literals written in
    /// the source, so a malformed one is a programming error that the first call reveals.
    public static func literal(_ text: StaticString) -> URL {
        guard let url = URL(string: text.description) else {
            preconditionFailure("Invalid URL literal \(text)")  // lint:allow fatal-error source literal, never runtime input
        }
        return url
    }
}
