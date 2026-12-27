import Dispatch
import Foundation
import Synchronization
public import VisionNativeCore

/// The Swift backend's connection to the live database file (ADR-270 decision 4). One actor
/// runs every statement, reads and writes alike, so a handler's body is never interleaved
/// with another's. The runtime suspends it while Bun is stopped and resumes it on the live
/// file; it opens lazily on the first use after `resume`, because Bun applies pending
/// migrations at boot and the ledger check refuses a file that is not at this build's head.
///
/// The actor runs on its own serial queue. SQLite blocks the thread it runs on (a statement, an
/// fsync, up to ten seconds of waiting for a lock), and on Swift's shared pool that thread would
/// be missing for everything else in the app.
public actor BackendDatabase: InProcessDatabaseHolder, Sendable {
    private nonisolated let queue = DatabaseQueue()
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// What this connection's writes changed, for the screens (ADR-296).
    public nonisolated let changes = DataChanges()

    private var path: String?
    private nonisolated let file = Mutex<FileIdentity?>(nil)
    private var suspended = true
    private var session: BackendSession?
    private var time: SQLTimestamps
    private let wall: @Sendable () -> SQLTimestamps.Instant

    public init(time: SQLTimestamps = SQLTimestamps()) {
        self.time = time
        wall = SQLConnectionClock.systemNow
    }

    /// Opens `path` straight away, for tests and tools that own the file. `wall` replaces the
    /// system clock, for a replay recorded at a fixed instant; `attachmentsDirectory` is the
    /// root the upload route stores files under, as the app's layout hands it over.
    public init(
        path: String, time: SQLTimestamps = SQLTimestamps(),
        wall: @escaping @Sendable () -> SQLTimestamps.Instant = SQLConnectionClock.systemNow,
        attachmentsDirectory: String? = nil
    ) {
        self.time = time
        self.wall = wall
        self.path = path
        self.attachmentsDirectory = attachmentsDirectory
        suspended = false
        file.withLock { $0 = FileIdentity(path: path) }
    }

    /// Whether the runtime has handed this connection a database file. Without one, every
    /// operation fails as backend-unavailable.
    public var isConfigured: Bool { path != nil }

    /// The database file's path, for the admin maintenance stats (`stat` of the file and
    /// its write-ahead log).
    public var filePath: String? { path }

    /// The epoch of the file behind the connection now. A service takes it when it is built, so
    /// the services of a replaced screen graph cannot reach a restored file.
    public nonisolated var epoch: DatabaseEpoch {
        DatabaseEpoch(database: ObjectIdentifier(self), file: file.withLock { $0 })
    }

    public func suspend() {
        session = nil
        suspended = true
    }

    /// The attachments root the delete/download routes read and write files under, as the
    /// app's layout knows it; nil until the runtime hands it over.
    public private(set) var attachmentsDirectory: String?

    public func resume(databasePath: String, attachmentsDirectory: String? = nil) {
        let opened = FileIdentity(path: databasePath)
        let replaced = file.withLock { file in
            defer { file = opened }
            return file != nil && opened != file
        }
        if replaced || databasePath != path { session = nil }
        let reopened = suspended && path != nil
        path = databasePath
        self.attachmentsDirectory = attachmentsDirectory
        suspended = false
        if reopened { onReopen?(replaced) }
    }

    /// Runs after each resume that follows a suspension (a restore, a backup's quiescent
    /// window), with whether the file was replaced: the once-per-process boot work that reads the
    /// database again, such as the resume of the restored file's queued AI investigations (Astra
    /// report 9 #4).
    private var onReopen: (@Sendable (_ replaced: Bool) -> Void)?

    public func setOnReopen(_ hook: (@Sendable (_ replaced: Bool) -> Void)?) { onReopen = hook }

    /// `resume` in the Bun backend's `APP_TIMEZONE`, which an explicit runtime.env value can
    /// set apart from the Mac's zone (Astra report 1, finding 22). An unknown zone keeps the
    /// current one; Bun refuses to start with it anyway.
    public func resume(databasePath: String, attachmentsDirectory: String?, timeZone: String?) {
        if let identifier = timeZone, let zone = TimeZone(identifier: identifier),
            zone.identifier != time.timeZone.identifier
        {
            time = SQLTimestamps(timeZone: zone)
            session = nil
        }
        resume(databasePath: databasePath, attachmentsDirectory: attachmentsDirectory)
    }

    /// The zone business dates are computed in.
    public var timeZoneIdentifier: String { time.timeZone.identifier }

    /// Runs `body` on the connection. Throws `DomainError.notReady` while suspended.
    @discardableResult
    public func run<T: Sendable>(_ body: @Sendable (BackendSession) throws -> T) throws -> T {
        let session = try openSession()
        defer { report(session) }
        return try body(session)
    }

    /// Drops the stored answers a body's writes outdate and tells the screens what changed, also
    /// when the body failed after a write of its own.
    private func report(_ session: BackendSession) {
        let written = session.connection.takeWrittenTables()
        if !written.isDisjoint(with: StoredForecasts.inputs) { StoredForecasts.drop(session) }
        changes.record(Set(written.compactMap(DataArea.holding)))
    }

    /// `run` for a body that only reads, and whose caller drops the answer once it is cancelled:
    /// cancelling the calling task then skips the body while it waits its turn, or stops it at the
    /// next statement or inside a long one. A body that writes all the same is not stopped from its
    /// first write on.
    public func read<T: Sendable>(_ body: @Sendable (BackendSession) throws -> T) throws -> T {
        try Task.checkCancellation()
        let session = try openSession()
        defer { report(session) }
        return try session.connection.stoppingWhenCancelled { try body(session) }
    }

    private func openSession() throws -> BackendSession {
        if let pinned = DatabaseEpoch.pinned, !pinned.allows(epoch) { throw CancellationError() }
        guard !suspended, let path else { throw DomainError.notReady }
        if let session { return session }
        let clock = SQLConnectionClock(wall: wall)
        let connection = try VisionDatabase.open(path: path, role: .writer, time: time, clock: clock)
        let opened = BackendSession(connection: connection, clock: clock, time: time)
        // The one-time regex engine review (ADR-277): a failed check leaves the patterns
        // unchecked, to be checked again at the next start, and never blocks the backend.
        DiagnosticLog.shared.attempt("recipient pattern review") { try RecipientPatternReview.run(opened) }
        session = opened
        return opened
    }
}

/// The serial queue of the database actor. Each job is a plain block on the queue. That is what
/// `DispatchSerialQueue` does as an executor, but the Thread Sanitizer sees the order of blocks
/// and not that of the jobs the Swift runtime hands over itself: it called two bodies that ran
/// one after the other a data race.
private final class DatabaseQueue: SerialExecutor {
    private let queue = DispatchQueue(label: "vision.database", autoreleaseFrequency: .workItem)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
    }

    func checkIsolated() { dispatchPrecondition(condition: .onQueue(queue)) }
}

/// One open connection and its SQL clock, as `connection.ts` keeps them: each statement
/// outside a transaction reads `now()` as its own start, and a transaction's statements
/// read the transaction's start.
public final class BackendSession {  // lint:allow public-sendable only the database's queue uses it (checkIsolated)
    let connection: SQLiteConnection
    let clock: SQLConnectionClock
    /// The session's time zone, the backend's `APP_TIMEZONE`.
    let time: SQLTimestamps
    private var savepoints = 0
    /// The exchange rates by day this connection has read.
    let historicalRates = HistoricalRates()

    init(connection: SQLiteConnection, clock: SQLConnectionClock, time: SQLTimestamps) {
        self.connection = connection
        self.clock = clock
        self.time = time
    }

    /// `todayAppDateString()`: today's calendar day in the session's zone, `YYYY-MM-DD`.
    func today() -> String {
        SQLTimestamps.formatDate(time.localDate(of: currentInstant()))
    }

    /// `new Date()`: the wall clock in milliseconds.
    func currentInstant() -> SQLTimestamps.Instant { clock.wall() }

    /// The stamp of the response caches (ADR-302): this connection's identity, the statements that
    /// changed data on it, and today, which many answers count from.
    func changeStamp() -> BackendChangeStamp {
        BackendChangeStamp(connection: connection.serial, changes: connection.answerChanges, day: today())
    }

    /// The stamp of the connection alone: an entry keyed by time, not by writes, still drops
    /// when a restore or reopen swaps the connection (Astra report 9 #12).
    func connectionStamp() -> BackendChangeStamp {
        BackendChangeStamp(connection: connection.serial, changes: 0)
    }

    private func statement<T>(_ body: () throws -> T) throws -> T {
        let inTransaction = clock.transactionStart != nil
        if inTransaction { try requireOpenTransaction() }
        if !inTransaction { clock.statementStart = currentInstant() }
        defer { if !inTransaction { clock.statementStart = nil } }
        return try body()
    }

    /// The rows of one statement.
    @discardableResult
    public func rows(_ sql: String, _ arguments: [SQLValue] = []) throws -> [SQLRow] {
        try statement { try connection.rows(sql, arguments) }
    }

    /// One statement's rows, handed to `body` until it answers false.
    func scan(_ sql: String, _ arguments: [SQLValue] = [], _ body: ([SQLValue]) throws -> Bool) throws {
        try statement { try connection.scan(sql, arguments, body) }
    }

    /// Runs one write statement and answers the rows it changed, without materializing any
    /// row (the affected-row count the TypeScript repositories read).
    @discardableResult
    public func write(_ sql: String, _ arguments: [SQLValue] = []) throws -> Int {
        try statement {
            try connection.query(sql, arguments)
            return connection.changes()
        }
    }

    /// The first row of one statement, or nil.
    @discardableResult
    public func row(_ sql: String, _ arguments: [SQLValue] = []) throws -> SQLRow? {
        try rows(sql, arguments).first
    }

    /// SQLite ends a whole transaction by itself on a full disk, an I/O error or an interrupted
    /// write. A body that handles such an error and goes on would then write outside any
    /// transaction, each statement kept on its own, so every later statement fails instead.
    private func requireOpenTransaction() throws {
        guard connection.isAutocommit else { return }
        throw DatabaseError(code: "25P01", message: "the database ended this transaction after an earlier failure")
    }

    /// Undoes a failed nested transaction. When SQLite cannot, the whole transaction ends, so that
    /// the enclosing body cannot commit half of the nested one.
    private func rollBack(toSavepoint name: String) {
        guard !connection.isAutocommit else { return }
        do {
            try connection.execute("ROLLBACK TO SAVEPOINT \(name)")
            try connection.execute("RELEASE SAVEPOINT \(name)")
        } catch {
            DiagnosticLog.shared.failure("savepoint rollback", error)
            rollBack()
        }
    }

    private func rollBack() {
        guard !connection.isAutocommit else { return }
        DiagnosticLog.shared.attempt("rollback") { try connection.execute("ROLLBACK") }
    }

    /// `withTransaction`: BEGIN IMMEDIATE, COMMIT on success, ROLLBACK on a throw. Inside a
    /// transaction it nests as connection.ts does: a savepoint, rolled back to on a throw.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        if clock.transactionStart != nil {
            try requireOpenTransaction()
            savepoints += 1
            let name = "vision_nested_tx_\(savepoints)"
            try connection.execute("SAVEPOINT \(name)")
            do {
                let result = try body()
                try connection.execute("RELEASE SAVEPOINT \(name)")
                return result
            } catch {
                rollBack(toSavepoint: name)
                throw error
            }
        }
        try connection.execute("BEGIN IMMEDIATE")
        clock.transactionStart = currentInstant()
        defer { clock.transactionStart = nil }
        do {
            let result = try body()
            try requireOpenTransaction()
            try connection.execute("COMMIT")
            return result
        } catch {
            rollBack()
            throw error
        }
    }

    /// Runs one piece of work that commits step by step, and flushes the disk once at its end.
    /// Inside a transaction there is one commit anyway, and `body` just runs.
    func flushingOnce<T>(_ body: () throws -> T) throws -> T {
        try connection.flushingOnce(body)
    }
}
