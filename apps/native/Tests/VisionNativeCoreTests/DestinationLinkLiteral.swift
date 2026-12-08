// The conformance's witness must be public, so this file imports the module publicly.
public import VisionNativeCore

/// Test harness (ADR-278): a link literal in an assertion decodes through the codec, so an
/// expectation written as link text compares by meaning, not by spelling.
extension DestinationURL.Link: ExpressibleByStringLiteral {
    public init(stringLiteral raw: String) {
        guard let link = DestinationURL.decode(raw) else { preconditionFailure("not a link: \(raw)") }
        self = link
    }

    /// The canonical path, for assertions written against a path.
    var path: String { DestinationURL.path(of: destination) }
}
