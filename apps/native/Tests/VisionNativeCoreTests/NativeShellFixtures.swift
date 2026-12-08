import Foundation

@testable import VisionNativeCore

extension NativeShellModel {
    /// Test fixture: the shell shows `route` in place of the current history entry and reads its
    /// settings, the way the host's startup leaves it. The document is marked ready, so the
    /// native screen shows once the settings read has settled (`settingsSettled()`).
    func show(_ route: NativeRoute) {
        setNativeDocumentState(.ready)
        replace(with: route.string)
        reloadSettings()
    }
}

/// Test harness (ADR-278): a link literal in an assertion decodes through the codec, so an
/// expectation written as link text compares by meaning, not by spelling.
extension DestinationURL.Link: @retroactive ExpressibleByStringLiteral {
    public init(stringLiteral raw: String) {
        guard let link = DestinationURL.decode(raw) else { preconditionFailure("not a link: \(raw)") }
        self = link
    }

    /// The canonical path, for assertions written against a path.
    var path: String { DestinationURL.path(of: destination) }
}
