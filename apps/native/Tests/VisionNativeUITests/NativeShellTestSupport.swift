import VisionNativeCore

extension NativeShellModel {
    /// Test fixture: the shell shows `raw`, decoded through the link codec, in place of the
    /// current history entry and reads its settings, the way the host's startup leaves it. The
    /// document is marked ready, so the native screen shows once the settings read has settled
    /// (`settingsSettled()`).
    func show(_ raw: String) {
        guard let link = DestinationURL.decode(raw) else { preconditionFailure("not a link: \(raw)") }
        setNativeDocumentState(.ready)
        replace(with: link)
        reloadSettings()
    }
}
