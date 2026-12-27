import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

/// List-74 #74: decoding a JSON value directly gives what decoding its text gives, for values,
/// for errors and for the places the errors name.
@Suite struct JSONValueDecoderTests {
    private indirect enum Shape: Decodable, Equatable {
        case leaf(Int)
        case list([Shape])

        init(from decoder: any Decoder) throws {
            if var list = try? decoder.unkeyedContainer() {
                var items: [Shape] = []
                while !list.isAtEnd { items.append(try list.decode(Shape.self)) }
                self = .list(items)
            } else {
                self = .leaf(try decoder.singleValueContainer().decode(Int.self))
            }
        }
    }

    private struct Record: Decodable, Equatable {
        enum Kind: String, Decodable { case one, two }
        struct Inner: Decodable, Equatable {
            let name: String
            let flags: [Bool?]
        }

        let id: Int
        let small: UInt8?
        let amount: Double
        let exact: Decimal?
        let kind: Kind?
        let inner: Inner?
        let list: [Inner]?
        let map: [String: Double]?
        let any: JSONValue?
        let link: URL?
        let bytes: Data?
        let day: Date?
        let shape: Shape?
    }

    private func outcome<T: Decodable>(_ body: () throws -> T) -> Result<T, Failure> {
        do { return .success(try body()) } catch let error as DecodingError {
            let kind: String
            switch error {
            case .keyNotFound: kind = "key"
            case .valueNotFound: kind = "value"
            case .typeMismatch: kind = "type"
            case .dataCorrupted: kind = "data"
            @unknown default: kind = "?"
            }
            return .failure(Failure(kind: kind, issues: APIClient.issues(error, dropping: 0)))
        } catch {
            return .failure(Failure(kind: "\(Swift.type(of: error))", issues: []))
        }
    }

    private struct Failure: Error, Equatable {
        let kind: String
        let issues: [String]
    }

    /// `namesPlace` is off where the text decoder's place is not fixed: two bad entries of one
    /// dictionary are met in any order.
    private func same<T: Decodable & Equatable>(_ type: T.Type, _ value: JSONValue, namesPlace: Bool = true) {
        let direct = outcome { try JSONValueDecoder.decode(type, from: value) }
        let text = outcome { try JSONDecoder().decode(type, from: JSONEncoder().encode(value)) }
        // For a number that does not fit, the text decoder names no field; the direct one does.
        let isPlaceless = text == .failure(Failure(kind: "data", issues: ["(root): Invalid value"]))
        if case (.failure(let one), .failure(let two)) = (direct, text), isPlaceless || !namesPlace {
            #expect(one.kind == two.kind, "\(value)")
        } else {
            #expect(direct == text, "\(value)")
        }
    }

    private static let full: [String: JSONValue] = [
        "id": .int(7), "small": .int(255), "amount": .int(3), "exact": .double(0.1), "kind": .string("two"),
        "inner": .object(["name": .string("é \"/\u{2028}"), "flags": .array([.bool(true), .null])]),
        "list": .array([.object(["name": .string(""), "flags": .array([])])]),
        "map": .object(["a": .double(1.5), "b": .int(2)]),
        "any": .object(["whole": .double(4), "part": .double(4.5), "big": .double(1e300), "none": .null]),
        "link": .string("https://example.com/a?b=c"), "bytes": .string("AAEC"), "day": .double(12.5),
        "shape": .array([.int(1), .array([]), .array([.int(2)])]), "unknown": .bool(false),
    ]

    @Test func everyFieldReadsAsItsTextReads() throws {
        same(Record.self, .object(Self.full))
        let record = try JSONValueDecoder.decode(Record.self, from: .object(Self.full))
        #expect(record.exact == Decimal(string: "0.1") && record.any?["whole"] == .int(4))
    }

    /// Every field once absent and once as each kind of value: the same answer or the same error.
    @Test func wrongAndMissingValuesFailAlike() {
        let odd: [JSONValue] = [
            .null, .bool(true), .int(0), .int(-1), .int(300), .int(Int.max), .double(0.5), .double(2), .double(-0.0),
            .double(1e16), .double(1e19), .double(1e300), .double(.leastNonzeroMagnitude), .double(123_456.789), .string(""),
            .string("one"), .string("a b"), .array([]), .array([.null]), .array([.int(1), .string("x")]), .object([:]),
            .object(["name": .int(1)]), .object(["name": .string("n"), "flags": .array([.bool(true), .int(2)])]),
        ]
        for field in Self.full.keys {
            var without = Self.full
            without[field] = nil
            same(Record.self, .object(without))
            for value in odd {
                var changed = Self.full
                changed[field] = value
                same(Record.self, .object(changed), namesPlace: field != "map")
            }
        }
        for value in odd {
            same(Record.self, value)
            same([Record].self, value)
            same([Int].self, value)
            same([String: Int].self, value, namesPlace: false)
            same(JSONValue.self, value)
            same(JSONValue?.self, value)
            same(Int?.self, value)
            same(Double.self, value)
            same(Decimal.self, value)
            same(String.self, value)
        }
    }

    /// A number JSON cannot hold fails before anything is decoded, as writing it fails.
    @Test func infiniteNumbersAreRefused() {
        same([String: Double].self, .object(["a": .double(.infinity)]))
        same(Record.self, .object(Self.full.merging(["unknown": .array([.double(.nan)])]) { $1 }))
        #expect(throws: EncodingError.self) { try APIResponse(status: 200, json: .double(.nan)) }
    }

    /// An answer kept as a value gives the client what the same answer as text gives.
    @Test func theClientReadsAValueAsItReadsText() throws {
        let bodies: [JSONValue] = [
            .object(["ok": .bool(true), "data": .object(Self.full), "meta": .object(["requestId": .string("r")])]),
            .object(["ok": .bool(true), "data": .object(["id": .string("x")]), "meta": .null]),
            .object(["ok": .bool(true), "data": .null]), .object(["ok": .bool(true)]),
            .object(["ok": .bool(false), "error": .object(["code": .string("NOT_FOUND"), "message": .string("m")])]),
            .object(Self.full), .array([]), .null,
        ]
        for body in bodies {
            for status in [200, 204, 404, 500] {
                let direct = try APIResponse(status: status, json: body)
                let text = APIResponse(status: status, body: direct.body)
                #expect(direct.json == body && text.json == nil)
                let left = APIClient.decodeSnapshot(direct, as: Record.self, label: "GET /x?y", preservingMeta: true)
                let right = APIClient.decodeSnapshot(text, as: Record.self, label: "GET /x?y", preservingMeta: true)
                switch (left, right) {
                case (.success(let one), .success(let two)): #expect(one.data == two.data && one.meta == two.meta)
                case (.failure(let one), .failure(let two)): #expect(one == two)
                default: Issue.record("\(left) differs from \(right)")
                }
            }
        }
    }
}
