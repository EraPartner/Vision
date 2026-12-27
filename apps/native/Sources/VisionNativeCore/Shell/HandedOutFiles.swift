public import Foundation

/// Copies the app makes for others to read: Quick Look, the share menu, a drag, the calendar app.
/// They hold receipts and exports, and another app may read one long after it was made, so each
/// stays until the next launch clears them. macOS itself clears the temporary folder much later.
public enum HandedOutFiles: Sendable {
    /// One folder per app, so the Demo's launch leaves Vision's copies alone.
    static func root(
        temporary: URL = FileManager.default.temporaryDirectory, bundle: String? = Bundle.main.bundleIdentifier
    ) -> URL {
        temporary.appendingPathComponent((bundle ?? "vision") + ".handed-out", isDirectory: true)
    }

    /// A folder of its own for one file, so the file keeps its own name.
    public static func folder(_ name: String = UUID().uuidString) throws -> URL {
        let folder = root().appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// Writes `data` as a file called `name`.
    public static func write(_ data: Data, name: String) throws -> URL {
        let file = try folder().appendingPathComponent(name.replacingOccurrences(of: "/", with: "_"))
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Removes one of the folders `folder(_:)` made.
    static func remove(folder name: String) { clear(root().appendingPathComponent(name, isDirectory: true)) }

    /// Removes the copies of earlier launches.
    public static func clear() { clear(root()) }

    static func clear(_ root: URL) {
        // Nothing to remove is the usual case, and a copy still open elsewhere may stay.
        try? FileManager.default.removeItem(at: root)
    }
}
