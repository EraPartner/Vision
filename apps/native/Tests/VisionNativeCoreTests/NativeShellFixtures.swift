import Foundation

@testable import VisionNativeCore

extension NativeShellModel {
    /// Test fixture: the shell shows `link` in place of the current history entry and reads its
    /// settings, the way the host's startup leaves it. The document is marked ready, so the
    /// native screen shows once the settings read has settled (`settingsSettled()`).
    func show(_ link: DestinationURL.Link) {
        setNativeDocumentState(.ready)
        replace(with: link)
        reloadSettings()
    }

    /// Test fixture: the current entry is replaced by its canonical link with one query value
    /// set, or removed for `nil`, decoded through the codec (a link written by hand).
    func replaceQuery(_ name: String, with value: String?) {
        let raw = link.string
        let parts = raw.split(separator: "?", maxSplits: 1)
        var pairs = parts.count > 1 ? parts[1].split(separator: "&").map(String.init) : []
        pairs.removeAll { $0 == name || $0.hasPrefix(name + "=") }
        if let value {
            pairs.append(name + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value))
        }
        let path = String(parts.first ?? "/")
        let next = pairs.isEmpty ? path : path + "?" + pairs.joined(separator: "&")
        guard let decoded = DestinationURL.decode(next) else { preconditionFailure("not a link: \(next)") }
        replace(with: decoded)
    }
}

extension StatisticsModel {
    /// Test fixture: Statistics appears for a link written as text, decoded through the codec.
    func appear(settings: NativeAppSettings, link: DestinationURL.Link, force: Bool = false) async {
        guard case .statistics(let tab, let window) = link.destination else { preconditionFailure("not Statistics") }
        await appear(settings: settings, tab: tab, window: window, force: force)
    }
}
