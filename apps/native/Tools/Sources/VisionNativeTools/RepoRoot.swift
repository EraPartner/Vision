import Foundation

/// A failure the command-line tools print as one line on stderr before they exit with 1.
public struct ToolError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// The repository root: `--repo <path>`, else the nearest directory at or above the current
/// one that holds `apps/native/Sources`.
public enum RepoRoot: Sendable {
    public static func resolve(arguments: [String], currentDirectory: String) throws -> String {
        if let index = arguments.firstIndex(of: "--repo") {
            guard index + 1 < arguments.count else { throw ToolError("--repo needs a path") }
            let path = absolute(arguments[index + 1], from: currentDirectory)
            guard isRepo(path) else { throw ToolError("\(path) has no apps/native/Sources") }
            return path
        }
        var directory = URL(fileURLWithPath: currentDirectory).standardizedFileURL.path
        while true {
            if isRepo(directory) { return directory }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory || parent.isEmpty {
                throw ToolError(
                    "No Vision repository (apps/native/Sources) at or above \(currentDirectory); pass --repo <path>.")
            }
            directory = parent
        }
    }

    /// `arguments` without `--repo <path>`.
    public static func strip(_ arguments: [String]) -> [String] {
        guard let index = arguments.firstIndex(of: "--repo") else { return arguments }
        var rest = arguments
        rest.removeSubrange(index..<min(index + 2, rest.count))
        return rest
    }

    static func absolute(_ path: String, from directory: String) -> String {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: directory).appendingPathComponent(path)
        return url.standardizedFileURL.path
    }

    private static func isRepo(_ directory: String) -> Bool {
        var isDirectory: ObjCBool = false
        let sources = (directory as NSString).appendingPathComponent("apps/native/Sources")
        return FileManager.default.fileExists(atPath: sources, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
