import Foundation

/// Decodes a `Decodable` type straight from a JSON value held in memory, as `JSONDecoder` with
/// its default strategies decodes that value's JSON text: the same values and the same
/// `DecodingError` cases and coding paths, without writing and reading the text (ADR-283).
enum JSONValueDecoder {
    static func decode<T: Decodable>(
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
        guard case .bool(let flag) = value else { throw mismatch(Bool.self) }
        return flag
    }

    func string() throws -> String {
        guard case .string(let text) = value else { throw mismatch(String.self) }
        return text
    }

    func double() throws -> Double {
        switch value {
        case .int(let number): return Double(number)
        case .double(let number): return number
        case .null, .bool, .string, .array, .object: throw mismatch(Double.self)
        }
    }

    func integer<Number: FixedWidthInteger & Decodable>(_ type: Number.Type) throws -> Number {
        let result: Number?
        switch value {
        case .int(let number): result = Number(exactly: number)
        case .double(let number): result = Number(exactly: number)
        case .null, .bool, .string, .array, .object: throw mismatch(type)
        }
        guard let result else {
            throw DecodingError.dataCorrupted(context("The number does not fit in \(type)."))
        }
        return result
    }

    /// The decimal digits of the number's JSON text, so 0.1 stays exactly 0.1.
    func decimal() throws -> Decimal {
        switch value {
        case .int(let number): return Decimal(number)
        case .double(let number):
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

    private func child(_ key: Key) throws -> JSONNode {
        let name = key.stringValue
        guard let value = fields[name] else {
            throw DecodingError.keyNotFound(key, node.context("No value associated with key \"\(name)\"."))
        }
        return node.child(value, .key(name))
    }

    /// `decodeIfPresent`: nil for an absent key or a null, in one lookup.
    private func present(_ key: Key) -> JSONNode? {
        let name = key.stringValue
        guard let value = fields[name], value != .null else { return nil }
        return node.child(value, .key(name))
    }

    func decodeNil(forKey key: Key) throws -> Bool { try child(key).value == .null }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try child(key).bool() }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try child(key).string() }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try child(key).double() }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { Float(try child(key).double()) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try child(key).integer(type) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try child(key).integer(type) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try child(key).integer(type) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try child(key).integer(type) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try child(key).integer(type) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try child(key).integer(type) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try child(key).integer(type) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try child(key).integer(type) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try child(key).integer(type) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try child(key).integer(type) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try child(key).decoded(type) }

    func decodeIfPresent(_ type: Bool.Type, forKey key: Key) throws -> Bool? { try present(key)?.bool() }
    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? { try present(key)?.string() }
    func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? { try present(key)?.double() }
    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? { try present(key)?.integer(type) }
    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        try present(key)?.decoded(type)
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

    /// Reads the current item, and moves on only when that succeeds.
    private mutating func next<T>(_ type: T.Type, _ read: (JSONNode) throws -> T) throws -> T {
        let result = try read(try current(type))
        currentIndex += 1
        return result
    }

    mutating func decodeNil() throws -> Bool {
        guard try current(JSONValue?.self).value == .null else { return false }
        currentIndex += 1
        return true
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try next(type) { try $0.bool() } }
    mutating func decode(_ type: String.Type) throws -> String { try next(type) { try $0.string() } }
    mutating func decode(_ type: Double.Type) throws -> Double { try next(type) { try $0.double() } }
    mutating func decode(_ type: Float.Type) throws -> Float { try next(type) { Float(try $0.double()) } }
    mutating func decode(_ type: Int.Type) throws -> Int { try next(type) { try $0.integer(type) } }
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
