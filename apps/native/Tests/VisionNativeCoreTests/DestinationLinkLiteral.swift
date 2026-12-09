// The conformance's witness must be public, so this file imports the module publicly.
public import VisionNativeCore

import Foundation

/// Test harness (ADR-278): a link literal in an assertion decodes through the codec, so an
/// expectation written as link text compares by meaning, not by spelling.
extension DestinationURL.Link: ExpressibleByStringInterpolation {
    public init(stringLiteral raw: String) {
        guard let link = DestinationURL.decode(raw) else { preconditionFailure("not a link: \(raw)") }
        self = link
    }

    /// The canonical path, for assertions written against a path.
    var path: String { DestinationURL.path(of: destination) }

    /// The canonical spelling, for assertions written against link text.
    var string: String { DestinationURL.encode(self) }

    /// A value of the canonical spelling's query, for assertions written against one parameter.
    func value(_ name: String) -> String? {
        guard let query = string.split(separator: "?", maxSplits: 1).dropFirst().first else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.first.map(String.init) == name else { continue }
            let raw = parts.count > 1 ? String(parts[1]) : ""
            return raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
        }
        return nil
    }
}
