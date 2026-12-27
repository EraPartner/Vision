public import Foundation

/// One request to the in-process backend, as the router matches it.
public struct APIRequest: Equatable, Sendable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: HTTPMethod, url: URL, headers: [String: String], body: Data?) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct APIResponse: Equatable, Sendable {
    private enum Content: Sendable {
        case bytes(Data)
        case json(JSONValue)
        case answer(any InProcessAnswer)
    }

    public var status: Int
    private let content: Content
    /// The response headers, names lowercased (a bulk export's `x-exported-count`).
    public var headers: [String: String]

    public init(status: Int, body: Data, headers: [String: String] = [:]) {
        self.status = status
        content = .bytes(body)
        self.headers = headers
    }

    /// An answer whose body stays a JSON value. Throws for a value JSON cannot hold (NaN).
    public init(status: Int, json: JSONValue, headers: [String: String] = [:]) throws {
        try JSONValueDecoder.requireFinite(json)
        self.status = status
        content = .json(json)
        self.headers = headers
    }

    /// A success answer held as a Swift value (ADR-292).
    public init(status: Int, answer: any InProcessAnswer, headers: [String: String] = [:]) {
        self.status = status
        content = .answer(answer)
        self.headers = headers
    }

    public static func == (lhs: APIResponse, rhs: APIResponse) -> Bool {
        lhs.status == rhs.status && lhs.headers == rhs.headers && lhs.json == rhs.json && lhs.bytes == rhs.bytes
    }

    /// The answer when the backend made it as a Swift value.
    public var answer: (any InProcessAnswer)? {
        if case .answer(let answer) = content { return answer }
        return nil
    }

    /// The body as a JSON value, when the answer was made in this process (ADR-283). A typed
    /// answer builds it on each read.
    public var json: JSONValue? {
        switch content {
        case .bytes: return nil
        case .json(let value): return value
        case .answer(let answer): return answer.envelope
        }
    }

    private var bytes: Data {
        if case .bytes(let data) = content { return data }
        return Data()
    }

    /// The body's bytes. A JSON value is written out on each read.
    public var body: Data {
        guard let json else { return bytes }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(json)) ?? Data()
    }
}
