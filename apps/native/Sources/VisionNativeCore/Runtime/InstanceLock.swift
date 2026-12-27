import Darwin
import Foundation
import Synchronization

/// `Darwin.flock` resolves to the `struct flock` initializer in Swift, so bind the
/// syscall by symbol name instead.
@_silgen_name("flock") private func c_flock(_ descriptor: Int32, _ operation: Int32) -> Int32

/// Single-instance semantics: Electron uses `app.requestSingleInstanceLock()` in its
/// userData directory; Vision Native holds an exclusive `flock` on
/// `<userData>/vision-native.lock` for the life of the process.
public protocol InstanceLocking: Sendable {
    /// True when this process holds (or now acquires) the lock; false when another
    /// process holds it.
    func acquire(_ path: String) throws -> Bool
}

/// `flock(LOCK_EX | LOCK_NB)` on a lock file whose descriptor stays open until exit.
public final class FileInstanceLock: InstanceLocking, Sendable {
    private let descriptors = Mutex<[String: Int32]>([:])

    public init() {}

    deinit {
        descriptors.withLock { for descriptor in $0.values { Darwin.close(descriptor) } }
    }

    public func acquire(_ path: String) throws -> Bool {
        try descriptors.withLock { descriptors in
            if descriptors[path] != nil { return true }
            let descriptor = Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC, mode_t(0o600))
            guard descriptor >= 0 else {
                throw FileSystemError.failed(path, String(cString: strerror(errno)))
            }
            if c_flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                let code = errno
                Darwin.close(descriptor)
                if code == EWOULDBLOCK { return false }
                throw FileSystemError.failed(path, String(cString: strerror(code)))
            }
            descriptors[path] = descriptor
            return true
        }
    }
}

/// Where lifecycle events are written.
public protocol RuntimeLogging: Sendable {
    func log(_ level: String, _ message: String)
    /// Called once the single-instance lock is held, so only the owning instance
    /// rotates the shared log.
    func rotate()
}

extension RuntimeLogging {
    public func rotate() {}
}

/// `<userData>/logs/main.log`, rotated once to `main.log.1` past 2 MB at startup, like
/// `initFileLogger` in `packaging/electron/main.ts`. Best effort: failures are ignored.
/// With `rotate: false` the constructor never renames the file; `rotate()` then does
/// it later, after the caller has taken the single-instance lock.
public final class FileRuntimeLog: RuntimeLogging, Sendable {
    public static let rotationThreshold = 2 * 1024 * 1024

    private struct State {
        var handle: FileHandle?
        var rotated = false
    }

    private let path: String
    private let state = Mutex(State())

    public init(path: String, rotate: Bool = true) {
        self.path = path
        // lint:allow discarded-error this is the log itself; without a folder it stays closed
        try? FileManager.default.createDirectory(
            atPath: PathUtilities.dirname(path), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        state.withLock {
            if rotate { Self.rotate(path, &$0) }
            $0.handle = Self.open(path)
        }
        log("log", "Vision Native logger started (pid \(ProcessInfo.processInfo.processIdentifier))")
    }

    private static func open(_ path: String) -> FileHandle? {
        let descriptor = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, mode_t(0o600))
        return descriptor >= 0 ? FileHandle(fileDescriptor: descriptor, closeOnDealloc: true) : nil
    }

    /// Renames a log past the threshold to `main.log.1`, at most once per instance.
    private static func rotate(_ path: String, _ state: inout State) {
        guard !state.rotated else { return }
        state.rotated = true
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
            size.intValue > rotationThreshold
        else { return }
        _ = Darwin.rename(path, "\(path).1")
    }

    public func rotate() {
        state.withLock {
            guard !$0.rotated else { return }
            Self.rotate(path, &$0)
            try? $0.handle?.close()
            $0.handle = Self.open(path)
        }
    }

    public func log(_ level: String, _ message: String) {
        let line = "\(isoTimestamp(Date())) [\(level)] \(redactDiagnostics(message))\n"
        // A line that cannot be written is lost: this is the log itself.
        state.withLock { try? $0.handle?.write(contentsOf: Data(line.utf8)) }
    }
}

/// Discards log lines (tests).
public struct NullRuntimeLog: RuntimeLogging, Sendable {
    public init() {}
    public func log(_ level: String, _ message: String) {}
}
