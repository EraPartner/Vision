import Darwin
public import Foundation
import Security

/// A failed backup or restore: a message for the interface and what to do about it.
public struct BackupFailure: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
    /// What the interface does about it, apart from showing the message.
    public enum Reason: Sendable {
        case passphraseRequired
        case passphraseInvalid
        /// A backup that a newer Vision wrote.
        case newerVersion
        case other
    }

    public let reason: Reason
    public let message: String

    public init(_ message: String, reason: Reason = .other) {
        self.message = message
        self.reason = reason
    }

    /// Any error of the work below as the failure of the whole backup or restore.
    public init(wrapping error: any Error) {
        self = error as? BackupFailure ?? BackupFailure(backupErrorMessage(error))
    }

    public var errorDescription: String? { AuthoredTexts.shown(message) }
    public var description: String { message }
}

/// The message of `error` as the code wrote it, for the log and for a failure that wraps it.
public func backupErrorMessage(_ error: any Error) -> String {
    switch error {
    case let failure as BackupFailure: return failure.message
    case let runtime as NativeRuntimeError: return runtime.message
    case let process as ProcessRunError: return process.message
    case let zip as ZipError: return zip.message
    case let database as DatabaseFileFailure: return database.message
    case let localized as any LocalizedError: return localized.errorDescription ?? String(describing: error)
    default: return (error as NSError).localizedDescription
    }
}

/// File helpers for backup and restore. They work on real paths with streaming I/O, so a
/// large dump or attachment tree is never held in memory.
public enum BackupFiles: Sendable {
    /// Read and write chunk size.
    public static let chunkSize = 1024 * 1024

    /// `crypto.randomBytes`.
    public static func randomBytes(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in  // lint:allow with-unsafe-bytes CommonCrypto C-interop, bytes consumed within the call
            guard let base = buffer.baseAddress else { return errSecSuccess }  // count == 0: nothing to fill
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else { throw BackupFailure("Secure random bytes are unavailable") }
        return bytes
    }

    /// The work folders of a backup and of a restore. They hold an unencrypted copy of the database.
    static let backupPrefix = "vision_bak_"
    static let restorePrefix = "vision_restore_"

    /// Removes the work folders that a crash or a forced quit left behind. macOS itself clears the
    /// temporary folder days later. Vision and its Demo share that folder, so one changed within the
    /// last hour stays: the other app may be using it.
    public static func clearLeftovers(in parent: String = NSTemporaryDirectory(), now: Date = Date()) {
        let folder = URL(fileURLWithPath: parent, isDirectory: true)
        let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey])
        for entry in entries ?? [] {
            let name = entry.lastPathComponent
            guard name.hasPrefix(backupPrefix) || name.hasPrefix(restorePrefix),
                let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]),
                values.isDirectory == true, let changed = values.contentModificationDate,
                now.timeIntervalSince(changed) > 3600
            else { continue }
            remove(entry.path)
        }
    }

    /// `fs.promises.mkdtemp(path.join(os.tmpdir(), prefix))`, private (0700).
    public static func makeTemporaryDirectory(prefix: String, in parent: String? = nil) throws -> String {
        let base = parent ?? NSTemporaryDirectory()
        var template = Array(PathUtilities.join(base, "\(prefix)XXXXXX").utf8CString)
        let created = template.withUnsafeMutableBufferPointer { buffer -> Bool in
            buffer.baseAddress.map { mkdtemp($0) != nil } ?? false
        }
        guard created else { throw BackupFailure("Could not create a temporary directory: \(String(cString: strerror(errno)))") }
        return String(decoding: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    public static func exists(_ path: String) -> Bool {
        var status = stat()
        return Darwin.lstat(path, &status) == 0
    }

    public static func isDirectory(_ path: String) -> Bool {
        var status = stat()
        return Darwin.lstat(path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFDIR
    }

    /// `fs.statSync(path).isFile()`: follows symlinks, like Electron. The path is
    /// resolved first because `Darwin.stat` resolves to the `struct stat` initializer in
    /// Swift (the same reason `InstanceLock` binds `flock` by symbol name).
    public static func isRegularFile(_ path: String) -> Bool {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var status = stat()
        return Darwin.lstat(resolved, &status) == 0 && (status.st_mode & S_IFMT) == S_IFREG
    }

    public static func size(_ path: String) -> UInt64? {
        var status = stat()
        guard Darwin.lstat(path, &status) == 0 else { return nil }
        return UInt64(status.st_size)
    }

    public static func modificationDate(_ path: String) -> Date? {
        var status = stat()
        guard Darwin.lstat(path, &status) == 0 else { return nil }
        let spec = status.st_mtimespec
        return Date(timeIntervalSince1970: Double(spec.tv_sec) + Double(spec.tv_nsec) / 1_000_000_000)
    }

    /// `fs.rm(path, { recursive: true, force: true })`.
    public static func remove(_ path: String) {
        guard exists(path) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    /// `mkdir -p` with `mode` for the directories it creates.
    public static func createDirectory(_ path: String, mode: Int = 0o700) throws {
        try FileManager.default.createDirectory(
            atPath: path, withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: mode)])
    }

    /// Opens a new (truncated) file for writing with `mode`.
    public static func createFile(_ path: String, mode: Int = 0o600) throws -> FileHandle {
        let descriptor = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, mode_t(mode))
        guard descriptor >= 0 else {
            throw BackupFailure("Could not create \(PathUtilities.basename(path)): \(String(cString: strerror(errno)))")
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    public static func openForReading(_ path: String) throws -> FileHandle {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw BackupFailure("The file \(PathUtilities.basename(path)) is missing or can't be read.")
        }
        return handle
    }

    /// Reads up to `count` bytes, looping over short reads; empty at end of file.
    public static func read(_ handle: FileHandle, upTo count: Int) throws -> Data {
        var collected = Data()
        while collected.count < count {
            guard let chunk = try handle.read(upToCount: count - collected.count), !chunk.isEmpty else { break }
            collected.append(chunk)
        }
        return collected
    }

    /// Reads exactly `count` bytes at `offset`, or throws `message`.
    public static func read(_ handle: FileHandle, at offset: UInt64, count: Int, message: String) throws -> [UInt8] {
        try handle.seek(toOffset: offset)
        let data = try read(handle, upTo: count)
        guard data.count == count else { throw BackupFailure(message) }
        return [UInt8](data)
    }
}

extension Array where Element == UInt8 {
    var hexString: String { FixedText.hex(self) }
}
