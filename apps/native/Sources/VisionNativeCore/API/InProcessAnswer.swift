/// A success answer the in-process backend holds as a Swift value (ADR-292). The client takes
/// the value as it is; the JSON body is built only for something that reads JSON, such as the
/// parity replay.
public protocol InProcessAnswer: Sendable {
    /// The answer as the screens hold it.
    var screenValue: any Sendable { get }
    /// The envelope's `data` as the wire contract writes it.
    func wireData() throws -> JSONValue
    /// The envelope's `meta`.
    var meta: [String: JSONValue] { get }
}

extension InProcessAnswer {
    /// `{ ok: true, data, meta }`.
    var envelope: JSONValue? {
        guard let data = try? wireData() else { return nil }
        return .object(["ok": .bool(true), "data": data, "meta": .object(meta)])
    }
}
