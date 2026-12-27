import Foundation

/// Decodes a `Decodable` type straight from a JSON value held in memory, as `JSONDecoder` with
/// its default strategies decodes that value's JSON text: the same values and the same
/// `DecodingError` cases and coding paths, without writing and reading the text (ADR-283).
package enum JSONValueDecoder {
    package static func decode<T: Decodable>(
        _ type: T.Type, from value: JSONValue, userInfo: [CodingUserInfoKey: any Sendable] = [:]
    ) throws -> T {
        try requireFinite(value)
        return try JSONNode(value: value, path: nil, options: userInfo).decoded(type)
    }

    /// JSON text has no NaN or infinity, so writing one fails as `JSONEncoder` fails.
    static func requireFinite(_ value: JSONValue) throws {
        switch value {
        case .double(let number):
            guard number.isFinite else {
                throw EncodingError.invalidValue(
                    number,
                    EncodingError.Context(
                        codingPath: [], debugDescription: "Unable to encode \(number) directly in JSON."))
            }
        case .array(let items): for item in items { try requireFinite(item) }
        case .object(let fields): for item in fields.values { try requireFinite(item) }
        case .null, .bool, .int, .string: return
        }
    }
}

/// One step of a coding path, linked to its parent so that a path costs nothing until an error
/// needs it.
private final class JSONPath: Sendable {
    enum Step: Sendable {
        case key(String)
        case index(Int)
    }

    let parent: JSONPath?
    let step: Step

    init(parent: JSONPath?, step: Step) {
        self.parent = parent
        self.step = step
    }

    static func keys(_ path: JSONPath?) -> [any CodingKey] {
        var keys: [any CodingKey] = []
        var next = path
        while let step = next {
            switch step.step {
            case .key(let name): keys.append(JSONPathKey(stringValue: name))
            case .index(let index): keys.append(JSONPathKey(intValue: index))
            }
            next = step.parent
        }
        return keys.reversed()
    }
}

private struct JSONPathKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init(intValue: Int) {
        stringValue = "Index \(intValue)"
        self.intValue = intValue
    }
}

/// The scalar a value holds, nil for another kind of value or a number that does not fit. The
/// containers read these first, so that a field costs no path; `JSONNode` names the failure.
extension JSONValue {
    fileprivate var scalarBool: Bool? {
        if case .bool(let flag) = self { return flag }
        return nil
    }

    fileprivate var scalarString: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    fileprivate var scalarDouble: Double? {
        switch self {
        case .int(let number): return Double(number)
        case .double(let number): return number
        case .null, .bool, .string, .array, .object: return nil
        }
    }

    fileprivate func scalarInteger<Number: FixedWidthInteger>(_ type: Number.Type) -> Number? {
        switch self {
        case .int(let number): return Number(exactly: number)
        case .double(let number): return Number(exactly: number)
        case .null, .bool, .string, .array, .object: return nil
        }
    }
}

/// A value with its place in the document.
private struct JSONNode: Decoder {
    let value: JSONValue
    let path: JSONPath?
    let options: [CodingUserInfoKey: any Sendable]

    var userInfo: [CodingUserInfoKey: Any] { options }  // lint:allow explicit-any the Decoder protocol names this type
    var codingPath: [any CodingKey] { JSONPath.keys(path) }

    func child(_ value: JSONValue, _ step: JSONPath.Step) -> JSONNode {
        JSONNode(value: value, path: JSONPath(parent: path, step: step), options: options)
    }

    func context(_ text: String) -> DecodingError.Context {
        DecodingError.Context(codingPath: codingPath, debugDescription: text)
    }

    /// The failure for a value of another kind: a missing one is named as such.
    func mismatch(_ type: any Decodable.Type) -> DecodingError {
        if case .null = value {
            return .valueNotFound(type, context("Expected \(type) but found null instead."))
        }
        return .typeMismatch(type, context("Expected to decode \(type) but found another kind of value."))
    }

    // MARK: Scalars

    func bool() throws -> Bool {
        guard let flag = value.scalarBool else { throw mismatch(Bool.self) }
        return flag
    }

    func string() throws -> String {
        guard let text = value.scalarString else { throw mismatch(String.self) }
        return text
    }

    func double() throws -> Double {
        guard let number = value.scalarDouble else { throw mismatch(Double.self) }
        return number
    }

    func integer<Number: FixedWidthInteger & Decodable>(_ type: Number.Type) throws -> Number {
        if let result = value.scalarInteger(type) { return result }
        guard value.scalarDouble != nil else { throw mismatch(type) }
        throw DecodingError.dataCorrupted(context("The number does not fit in \(type)."))
    }

    /// The decimal digits of the number's JSON text, so 0.1 stays exactly 0.1.
    func decimal() throws -> Decimal {
        switch value {
        case .int(let number): return Decimal(number)
        case .double(let number):
            let (digits, exponent) = number == 0 ? (0, 0) : JavaScriptNumberText.shortestDigits(number.magnitude)
            if digits > 0, (-20...20).contains(exponent) {
                return Decimal(sign: number < 0 ? .minus : .plus, exponent: exponent, significand: Decimal(digits))
            }
            guard let result = Decimal(string: number.description) else {
                throw DecodingError.dataCorrupted(context("The number does not fit in Decimal."))
            }
            return result
        case .null, .bool, .string, .array, .object: throw mismatch(Decimal.self)
        }
    }

    /// The value as its text reads back: a whole number is an integer.
    var normalized: JSONValue {
        switch value {
        case .double(let number): return Int(exactly: number).map(JSONValue.int) ?? value
        case .array(let items): return .array(items.map { child($0).normalized })
        case .object(let fields): return .object(fields.mapValues { child($0).normalized })
        case .null, .bool, .int, .string: return value
        }
    }

    private func child(_ value: JSONValue) -> JSONNode { JSONNode(value: value, path: nil, options: [:]) }

    // MARK: Any type

    /// The types `JSONDecoder` reads itself, then the type's own `init(from:)`.
    func decoded<T: Decodable>(_ type: T.Type) throws -> T {
        if type == JSONValue.self, let result = normalized as? T { return result }
        if type == Decimal.self, let result = try decimal() as? T { return result }
        if type == URL.self {
            guard let result = URL(string: try string()) as? T else {
                throw DecodingError.dataCorrupted(context("Invalid URL string."))
            }
            return result
        }
        if type == Data.self {
            guard let result = Data(base64Encoded: try string()) as? T else {
                throw DecodingError.dataCorrupted(context("Encountered Data is not valid Base64."))
            }
            return result
        }
        return try T(from: self)
    }

    // MARK: Decoder

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let fields) = value else { throw mismatch([String: JSONValue].self) }
        return KeyedDecodingContainer(JSONKeyedContainer<Key>(node: self, fields: fields))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .array(let items) = value else { throw mismatch([JSONValue].self) }
        return JSONListContainer(node: self, items: items)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { JSONSingleContainer(node: self) }
}

private struct JSONSingleContainer: SingleValueDecodingContainer {
    let node: JSONNode
    var codingPath: [any CodingKey] { node.codingPath }

    func decodeNil() -> Bool { node.value == .null }
    func decode(_ type: Bool.Type) throws -> Bool { try node.bool() }
    func decode(_ type: String.Type) throws -> String { try node.string() }
    func decode(_ type: Double.Type) throws -> Double { try node.double() }
    func decode(_ type: Float.Type) throws -> Float { Float(try node.double()) }
    func decode(_ type: Int.Type) throws -> Int { try node.integer(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try node.integer(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try node.integer(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try node.integer(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try node.integer(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try node.integer(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try node.integer(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try node.integer(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try node.integer(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try node.integer(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try node.decoded(type) }
}

private struct JSONKeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let node: JSONNode
    let fields: [String: JSONValue]
    var codingPath: [any CodingKey] { node.codingPath }
    var allKeys: [Key] { fields.keys.compactMap(Key.init(stringValue:)) }

    func contains(_ key: Key) -> Bool { fields[key.stringValue] != nil }

    private func node(_ value: JSONValue, _ key: Key) -> JSONNode { node.child(value, .key(key.stringValue)) }

    private func value(_ key: Key) throws -> JSONValue {
        guard let value = fields[key.stringValue] else {
            throw DecodingError.keyNotFound(
                key, node.context("No value associated with key \"\(key.stringValue)\"."))
        }
        return value
    }

    private func child(_ key: Key) throws -> JSONNode { node(try value(key), key) }

    /// The value of `decodeIfPresent`: nil for an absent key or a null, in one lookup.
    private func present(_ key: Key) -> JSONValue? {
        guard let value = fields[key.stringValue], value != .null else { return nil }
        return value
    }

    private func integer<Number: FixedWidthInteger & Decodable>(_ type: Number.Type, _ key: Key) throws -> Number {
        let value = try value(key)
        return try value.scalarInteger(type) ?? node(value, key).integer(type)
    }

    private func double(_ key: Key) throws -> Double {
        let value = try value(key)
        return try value.scalarDouble ?? node(value, key).double()
    }

    func decodeNil(forKey key: Key) throws -> Bool { try value(key) == .null }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool {
        let value = try value(key)
        return try value.scalarBool ?? node(value, key).bool()
    }
    func decode(_ type: String.Type, forKey key: Key) throws -> String {
        let value = try value(key)
        return try value.scalarString ?? node(value, key).string()
    }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try double(key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { Float(try double(key)) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try integer(type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try integer(type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try integer(type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try integer(type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try integer(type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try integer(type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try integer(type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try integer(type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try integer(type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try integer(type, key) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try child(key).decoded(type) }

    func decodeIfPresent(_ type: Bool.Type, forKey key: Key) throws -> Bool? {
        guard let value = present(key) else { return nil }
        return try value.scalarBool ?? node(value, key).bool()
    }
    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? {
        guard let value = present(key) else { return nil }
        return try value.scalarString ?? node(value, key).string()
    }
    func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? {
        guard let value = present(key) else { return nil }
        return try value.scalarDouble ?? node(value, key).double()
    }
    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? {
        guard let value = present(key) else { return nil }
        return try value.scalarInteger(type) ?? node(value, key).integer(type)
    }
    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let value = present(key) else { return nil }
        return try node(value, key).decoded(type)
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws -> KeyedDecodingContainer<NestedKey> {
        try child(key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try child(key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder { node.child(fields["super"] ?? .null, .key("super")) }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        node.child(fields[key.stringValue] ?? .null, .key(key.stringValue))
    }
}

private struct JSONListContainer: UnkeyedDecodingContainer {
    let node: JSONNode
    let items: [JSONValue]
    private(set) var currentIndex = 0

    init(node: JSONNode, items: [JSONValue]) {
        self.node = node
        self.items = items
    }

    var codingPath: [any CodingKey] { node.codingPath }
    var count: Int? { items.count }
    var isAtEnd: Bool { currentIndex >= items.count }

    private func current<T>(_ type: T.Type) throws -> JSONNode {
        guard currentIndex < items.count else {
            throw DecodingError.valueNotFound(
                type, node.child(.null, .index(currentIndex)).context("Unkeyed container is at end."))
        }
        return node.child(items[currentIndex], .index(currentIndex))
    }

    /// Reads the current item, and moves on only when that succeeds: the item's `scalar` when it
    /// has one, else what `read` makes of the item in its place.
    private mutating func next<T>(
        _ type: T.Type, scalar: (JSONValue) -> T? = { _ in nil }, _ read: (JSONNode) throws -> T
    ) throws -> T {
        if currentIndex < items.count, let result = scalar(items[currentIndex]) {
            currentIndex += 1
            return result
        }
        let result = try read(try current(type))
        currentIndex += 1
        return result
    }

    mutating func decodeNil() throws -> Bool {
        guard try current(JSONValue?.self).value == .null else { return false }
        currentIndex += 1
        return true
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try next(type, scalar: \.scalarBool) { try $0.bool() } }
    mutating func decode(_ type: String.Type) throws -> String { try next(type, scalar: \.scalarString) { try $0.string() } }
    mutating func decode(_ type: Double.Type) throws -> Double {
        try next(type, scalar: \.scalarDouble) { try $0.double() }
    }
    mutating func decode(_ type: Float.Type) throws -> Float { try next(type) { Float(try $0.double()) } }
    mutating func decode(_ type: Int.Type) throws -> Int {
        try next(type, scalar: { $0.scalarInteger(type) }) { try $0.integer(type) }
    }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try next(type) { try $0.integer(type) } }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try next(type) { try $0.integer(type) } }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next(type) { try $0.decoded(type) } }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type
    ) throws -> KeyedDecodingContainer<NestedKey> {
        try next(KeyedDecodingContainer<NestedKey>.self) { try $0.container(keyedBy: type) }
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try next((any UnkeyedDecodingContainer).self) { try $0.unkeyedContainer() }
    }

    mutating func superDecoder() throws -> any Decoder {
        try next((any Decoder).self) { $0 }
    }
}
