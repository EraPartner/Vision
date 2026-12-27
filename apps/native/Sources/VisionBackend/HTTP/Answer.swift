import Foundation
import VisionNativeCore

/// What an area answers a request with: the value the screens hold, and the JSON form of the
/// wire contract for the parity replay and the AI tools (ADR-292). The JSON is built only when
/// something asks for it, so a screen's read builds none.
struct Answer<Value: Decodable & Equatable & Sendable>: Sendable {
    let status: Int
    /// Headers the route sets beside the envelope's.
    let headers: [String: String]
    /// Route-specific envelope metadata.
    let meta: [String: JSONValue]
    /// The answer as the screens hold it.
    let value: Value
    private let wire: @Sendable () throws -> JSONValue

    init(
        status: Int = 200, headers: [String: String] = [:], meta: [String: JSONValue] = [:], value: Value,
        data: @escaping @autoclosure @Sendable () throws -> JSONValue
    ) {
        self.status = status
        self.headers = headers
        self.meta = meta
        self.value = value
        wire = data
    }

    /// The JSON form.
    var data: JSONValue { get throws { try wire() } }
}

/// What a served operation returns: a typed `Answer`, or a `HandlerResult` for a file, an
/// empty answer and a stored JSON document.
protocol BackendAnswer: Sendable {
    /// The JSON form of the envelope's `data`.
    var data: JSONValue { get throws }
    func handlerResult() throws -> HandlerResult
}

extension HandlerResult: BackendAnswer {
    func handlerResult() -> HandlerResult { self }
}

extension Answer: BackendAnswer {
    func handlerResult() -> HandlerResult {
        HandlerResult(status: status, headers: headers, meta: meta, answer: self)
    }
}

extension Answer: InProcessAnswer {
    var screenValue: any Sendable { value }
    func wireData() throws -> JSONValue { try data }
}

/// A result whose JSON form can hold what no screen type holds, such as a currency that is no
/// ISO code. The screens' reads refuse it; the wire contract still answers it.
protocol WireOnlyAnswerable: Sendable {
    associatedtype Value: Decodable & Equatable & Sendable
    func screenValue() throws -> Value
    func wireForm() -> JSONValue
}

extension HandlerResult {
    /// The typed answer, or its JSON form alone when no screen type holds it.
    init(_ result: some WireOnlyAnswerable) throws {
        do {
            self = Answer(value: try result.screenValue(), data: result.wireForm()).handlerResult()
        } catch is DecodingError {
            self.init(data: result.wireForm())
        }
    }
}

/// The screen values of what the areas read as text and doubles, equal to what decoding the
/// JSON form gives.
enum ScreenValue {
    /// A stored value the screen type does not hold, such as a currency that is no ISO code:
    /// the failure decoding its JSON form gives.
    static func refused(_ value: some Sendable) -> DecodingError {
        .dataCorrupted(.init(codingPath: [], debugDescription: "\"\(value)\" is not a value of the screen type"))
    }

    /// The digits of the number's shortest text, as a JSON number is read (0.1 stays 0.1).
    static func decimal(_ number: Double) throws -> Decimal {
        if number.rounded(.towardZero) == number, abs(number) < 9.0e15 { return Decimal(Int(number)) }
        guard number.isFinite, let value = Decimal(string: number.description) else { throw refused(number) }
        return value
    }

    static func decimal(ifPresent number: Double?) throws -> Decimal? {
        guard let number else { return nil }
        return try decimal(number)
    }

    static func decimal(_ number: PrecisionDecimal) throws -> Decimal { try decimal(number.toNumber) }

    /// The number a stored decimal text writes.
    static func decimal(text: String?) throws -> Decimal? {
        guard let text else { return nil }
        guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), !value.isNaN else {
            throw refused(text)
        }
        return value
    }

    static func day(_ text: String) throws -> CalendarDay {
        guard let day = CalendarDay(text) else { throw refused(text) }
        return day
    }

    static func day(ifPresent text: String?) throws -> CalendarDay? {
        guard let text else { return nil }
        return try day(text)
    }

    static func instant(_ text: String) throws -> Instant {
        guard let instant = Instant(text) else { throw refused(text) }
        return instant
    }

    static func instant(ifPresent text: String?) throws -> Instant? {
        guard let text else { return nil }
        return try instant(text)
    }

    static func currency(_ text: String) throws -> CurrencyCode {
        guard let code = CurrencyCode(rawValue: text) else { throw refused(text) }
        return code
    }

    static func currency(ifPresent text: String?) throws -> CurrencyCode? {
        guard let text else { return nil }
        return try currency(text)
    }

    static func integer(_ number: Double) throws -> Int {
        guard let value = Int(exactly: number) else { throw refused(number) }
        return value
    }
}

extension Answer where Value: Encodable {
    /// An answer whose wire form is its value's own (`JSONValue.wire`), with the empty `links`
    /// list most answers carry when `links` is set.
    init(
        status: Int = 200, _ value: Value, omitting: Set<String> = [], links: Bool = false,
        headers: [String: String] = [:], meta: [String: JSONValue] = [:]
    ) {
        self.init(
            status: status, headers: headers, meta: meta, value: value,
            data: try JSONValue.wire(value, omitting: omitting).linked(links))
    }
}

extension JSONValue {
    /// The object with an empty `links` list.
    func linked(_ links: Bool = true) -> JSONValue {
        guard links, case .object(var fields) = self else { return self }
        fields["links"] = .array([])
        return .object(fields)
    }
}

extension WireValue {
    /// A screen's decimal as the JSON number it was read from.
    static func decimal(_ value: Decimal) -> WireValue { .number(NumberText.fromString(value.description)) }
}
