import Foundation

/// A string enum that stays open: a value this client does not know decodes to `.unknown` and
/// encodes back unchanged. A conforming enum declares its cases, `unknown(String)`, the list of
/// known cases and `rawValue`; the lookup and the JSON form follow from those.
public protocol OpenStringEnum: RawRepresentable, Codable, Hashable, CaseIterable, Sendable
where RawValue == String, AllCases == [Self] {
    /// Every case except `unknown`, in the API's order.
    static var allKnownCases: [Self] { get }
    static func unknown(_ value: String) -> Self
    init(rawValue: String)
}

extension OpenStringEnum {
    public static var allCases: [Self] { allKnownCases }

    public init(rawValue: String) {
        self = Self.allKnownCases.first { $0.rawValue == rawValue } ?? .unknown(rawValue)
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
