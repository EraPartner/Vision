import Foundation
import VisionNativeCore

extension JSONValue {
    /// The wire form of a screen model whose fields are the wire contract's: a field without a
    /// value is written as `null`, as the contract writes the nullable columns of a row.
    /// `omitting` are the fields the contract leaves out instead, at any depth.
    static func wire(_ value: some Encodable, omitting: Set<String> = []) throws -> JSONValue {
        try WireEncoder.encode(value, omitting: omitting)
    }
}

/// Encodes a value into a `JSONValue`, without JSON text. `JSONEncoder` leaves a field without
/// a value out; the wire contract writes most of them as `null`.
private struct WireEncoder: Encoder {
    let omitting: Set<String>
    let codingPath: [any CodingKey]
    let node: Node
    var userInfo: [CodingUserInfoKey: Any] { [:] }  // lint:allow explicit-any the Encoder requirement

    /// What the containers of one value write into.
    final class Node {
        var value: JSONValue?
        var fields: [String: Node]?
        var items: [Node]?

        var result: JSONValue {
            if let value { return value }
            if let fields { return .object(fields.mapValues(\.result)) }
            return .array((items ?? []).map(\.result))
        }
    }

    static func encode(_ value: some Encodable, omitting: Set<String>) throws -> JSONValue {
        let encoder = WireEncoder(omitting: omitting, codingPath: [], node: Node())
        try encoder.write(value)
        return encoder.node.result
    }

    func write(_ value: some Encodable) throws {
        switch value {
        case let value as JSONValue: node.value = value
        case let value as Decimal: node.value = try Self.number(value)
        case let value as URL: node.value = .string(value.absoluteString)
        default: try value.encode(to: self)
        }
    }

    /// A JSON number of the decimal's own digits.
    static func number(_ value: Decimal) throws -> JSONValue {
        let text = value.description
        if let integer = Int(text) { return .int(integer) }
        guard let number = Double(text) else { throw EncodingError.invalidValue(value, .init(codingPath: [], debugDescription: "not a number")) }
        return .double(number)
    }

    static func number(_ value: Double, at path: [any CodingKey]) throws -> JSONValue {
        guard value.isFinite else {
            throw EncodingError.invalidValue(value, .init(codingPath: path, debugDescription: "\(value) is no JSON number"))
        }
        return Int(exactly: value).map(JSONValue.int) ?? .double(value)
    }

    func child(_ key: any CodingKey) -> WireEncoder {
        WireEncoder(omitting: omitting, codingPath: codingPath + [key], node: Node())
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        if node.fields == nil { node.fields = [:] }
        return KeyedEncodingContainer(Fields(encoder: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        node.items = []
        return Items(encoder: self)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { Single(encoder: self) }
}

extension WireEncoder {
    struct Fields<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let encoder: WireEncoder
        var codingPath: [any CodingKey] { encoder.codingPath }

        private func field(_ key: Key) -> WireEncoder {
            let child = encoder.child(key)
            encoder.node.fields?[key.stringValue] = child.node
            return child
        }

        func encodeNil(forKey key: Key) { field(key).node.value = .null }
        func encode(_ value: some Encodable, forKey key: Key) throws { try field(key).write(value) }

        func encodeIfPresent(_ value: (some Encodable)?, forKey key: Key) throws {
            if let value {
                try encode(value, forKey: key)
            } else if !encoder.omitting.contains(key.stringValue) {
                encodeNil(forKey: key)
            }
        }
        // The scalar requirements have default bodies of their own that leave `nil` out.
        func encodeIfPresent(_ value: Bool?, forKey key: Key) throws { try optional(value, key) }
        func encodeIfPresent(_ value: String?, forKey key: Key) throws { try optional(value, key) }
        func encodeIfPresent(_ value: Double?, forKey key: Key) throws { try optional(value, key) }
        func encodeIfPresent(_ value: Int?, forKey key: Key) throws { try optional(value, key) }

        private func optional<Value: Encodable>(_ value: Value?, _ key: Key) throws {
            if let value {
                try encode(value, forKey: key)
            } else if !encoder.omitting.contains(key.stringValue) {
                encodeNil(forKey: key)
            }
        }

        func nestedContainer<Nested: CodingKey>(keyedBy type: Nested.Type, forKey key: Key)
            -> KeyedEncodingContainer<Nested>
        {
            field(key).container(keyedBy: type)
        }
        func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer { field(key).unkeyedContainer() }
        func superEncoder() -> any Encoder { encoder }
        func superEncoder(forKey key: Key) -> any Encoder { field(key) }
    }

    struct Items: UnkeyedEncodingContainer {
        let encoder: WireEncoder
        var codingPath: [any CodingKey] { encoder.codingPath }
        var count: Int { encoder.node.items?.count ?? 0 }

        private func item() -> WireEncoder {
            let child = WireEncoder(omitting: encoder.omitting, codingPath: encoder.codingPath, node: Node())
            encoder.node.items?.append(child.node)
            return child
        }

        func encodeNil() { item().node.value = .null }
        func encode(_ value: some Encodable) throws { try item().write(value) }
        func nestedContainer<Nested: CodingKey>(keyedBy type: Nested.Type) -> KeyedEncodingContainer<Nested> {
            item().container(keyedBy: type)
        }
        func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { item().unkeyedContainer() }
        func superEncoder() -> any Encoder { item() }
    }

    struct Single: SingleValueEncodingContainer {
        let encoder: WireEncoder
        var codingPath: [any CodingKey] { encoder.codingPath }

        func encodeNil() { encoder.node.value = .null }
        func encode(_ value: Bool) { encoder.node.value = .bool(value) }
        func encode(_ value: String) { encoder.node.value = .string(value) }
        func encode(_ value: Double) throws { encoder.node.value = try WireEncoder.number(value, at: codingPath) }
        func encode(_ value: Float) throws { try encode(Double(value)) }
        func encode(_ value: Int) { encoder.node.value = .int(value) }
        func encode(_ value: Int8) { encode(Int(value)) }
        func encode(_ value: Int16) { encode(Int(value)) }
        func encode(_ value: Int32) { encode(Int(value)) }
        func encode(_ value: Int64) { encode(Int(value)) }
        func encode(_ value: UInt) throws { try encode(Double(value)) }
        func encode(_ value: UInt8) { encode(Int(value)) }
        func encode(_ value: UInt16) { encode(Int(value)) }
        func encode(_ value: UInt32) { encode(Int(value)) }
        func encode(_ value: UInt64) throws { try encode(Double(value)) }
        func encode(_ value: some Encodable) throws { try encoder.write(value) }
    }
}
