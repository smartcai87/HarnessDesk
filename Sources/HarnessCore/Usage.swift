import Foundation
import SQLite3

/// One line of the optional usage history: when, what, and which app or session.
/// It has no room for a prompt, a reply, a window title or a path.
public struct UsageEvent: Equatable, Sendable {
    /// The raw values are the stored form. Add cases, never rename one.
    public enum Kind: String, CaseIterable, Sendable {
        /// History was switched on or off, or Harness Desk started or quit with it on.
        /// Nothing is known about the time outside a start and the next stop. A start
        /// with no stop before it means Harness Desk did not get to quit in order.
        case recordingStarted = "record.start", recordingStopped = "record.stop"
        /// A listed app was found running, or no longer.
        case appOpened = "app.open", appQuit = "app.quit"
        /// Harness Desk asked the app to quit because it had gone unused. The app
        /// may still have refused, in which case no `app.quit` follows.
        case retired = "app.retire"
        /// An app joined or left the list. Leaving ends what is known about it.
        case appAdded = "app.add", appRemoved = "app.remove"
        /// A listed app came to the front. With no app, something unlisted did.
        case focus
        /// The app was picked in Harness Desk. The line names a session when the app
        /// was handed a link to it. Whether the app showed it is not known.
        case switched = "switch"
        /// A task typed into Harness Desk was handed to the app: put in the composer
        /// of a new session, or copied for the user to paste. The task is not kept.
        /// When the user took up a proposal of the brain's, `proposed` is the app the
        /// brain had picked: the same one, or another if the user changed it. A task
        /// that went over without a click has none, since nobody chose.
        case dispatched = "dispatch"
        /// Unread results were marked as read by hand.
        case read
        /// Something was said to the brain. What was said is not kept.
        case asked = "brain.ask"
        /// The brain proposed the app for a task, or read the sums of the last
        /// seven days. Neither the task nor the sums are kept.
        case picked = "brain.pick", looked = "brain.look"
        /// A proposal of the brain's was turned down. One that is taken up
        /// leaves a `dispatch` line instead.
        case dropped = "brain.drop"
        /// The displays slept or woke. An app in front of a dark screen is not in use.
        case screenOff = "screen.off", screenOn = "screen.on"
        /// A quiet session began working. A turn already under way when history
        /// starts has no such line, and neither has one the client's files hide.
        case turnStarted = "turn.start"
        /// It stopped to ask for permission, or to ask a question.
        case approvalAsked = "ask.approval", questionAsked = "ask.question"
        /// That request was answered or went away.
        case answered = "ask.answered"
        /// The turn finished with a reply, or stopped without one.
        case turnEnded = "turn.end", turnStopped = "turn.stop"
        /// The brain read the waiting list. What it read is not kept.
        case peeked = "brain.pending"
        /// A rule of the user's answered a request for leave, so the client never
        /// asked. What the request was about is not kept here.
        case allowed = "ask.auto"
        /// A result its client called finished was taken off the unread count
        /// without being opened.
        case settled = "result.auto"
    }

    public var kind: Kind
    public var at: Date
    /// Bundle identifier.
    public var app: String?
    /// The client's own identifier for the session.
    public var session: String?
    /// Bundle identifier of the app the brain had picked for a task the user handed over.
    public var proposed: String?

    public init(_ kind: Kind, at: Date, app: String? = nil, session: String? = nil, proposed: String? = nil) {
        self.kind = kind
        self.at = at
        self.app = app
        self.session = session
        self.proposed = proposed
    }
}

/// The usage history on this Mac, private to the user. Creating one creates the
/// file, so nothing should make one before history is switched on. Use it from
/// one queue. Releasing it closes the file.
public final class UsageStore {
    public enum Failure: Error { case sqlite(Int32), unusable }
    public let file: URL
    private let retention: TimeInterval
    private let limit: Int
    private let db: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// How long an event is kept unless a store is told otherwise.
    public static let retention: TimeInterval = 180 * 86400

    /// Events older than `retention` seconds are forgotten, and so is anything
    /// beyond the newest `limit`, which only a runaway client could reach.
    public init(file: URL, retention: TimeInterval = UsageStore.retention, limit: Int = 500_000) throws {
        self.file = file
        self.retention = retention
        self.limit = limit
        db = try Self.open(file)
    }

    deinit { sqlite3_close(db) }

    private static func open(_ file: URL) throws -> OpaquePointer {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if let found = try? fm.attributesOfItem(atPath: file.path) {
            // Not through a link, and not over something that is no file of ours.
            guard found[.type] as? FileAttributeType == .typeRegular else { throw Failure.unusable }
        } else if !fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) {
            throw Failure.unusable
        }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let handle else {
            let code = sqlite3_errcode(handle)
            sqlite3_close(handle)
            throw Failure.sqlite(code)
        }
        do {
            sqlite3_busy_timeout(handle, 250)
            // The journal files SQLite keeps beside the database inherit its permissions.
            try exec(handle, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON")
            var version: Int32 = -1
            try query(handle, "PRAGMA user_version", row: { version = sqlite3_column_int($0, 0) })
            switch version {
            case 0:
                try exec(handle, """
                    BEGIN;
                    CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, at REAL NOT NULL,
                        kind TEXT NOT NULL, app TEXT, session TEXT, proposed TEXT);
                    CREATE INDEX IF NOT EXISTS events_at ON events (at);
                    PRAGMA user_version = 2;
                    COMMIT
                    """)
            // From before a hand-over said which app the brain had picked.
            case 1: try exec(handle, "BEGIN; ALTER TABLE events ADD COLUMN proposed TEXT; PRAGMA user_version = 2; COMMIT")
            case 2: break
            // Written by a newer Harness Desk. Leave it alone.
            default: throw Failure.unusable
            }
        } catch {
            sqlite3_close(handle)
            throw error
        }
        return handle
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.sqlite(sqlite3_errcode(db)) }
    }

    /// One statement. `bind` fills in its parameters and `row` sees each result.
    private static func query(_ db: OpaquePointer, _ sql: String, bind: (OpaquePointer) -> Void = { _ in },
                              row: (OpaquePointer) -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure.sqlite(sqlite3_errcode(db))
        }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw Failure.sqlite(sqlite3_errcode(db))
            }
        }
    }

    private static func bind(_ statement: OpaquePointer, _ index: Int32, _ text: String?) {
        if let text { sqlite3_bind_text(statement, index, text, -1, transient) } else { sqlite3_bind_null(statement, index) }
    }

    /// All or nothing.
    public func append(_ events: [UsageEvent]) throws {
        guard !events.isEmpty else { return }
        try Self.exec(db, "BEGIN IMMEDIATE")
        do {
            for event in events {
                try Self.query(db, "INSERT INTO events (at, kind, app, session, proposed) VALUES (?,?,?,?,?)", bind: {
                    sqlite3_bind_double($0, 1, event.at.timeIntervalSince1970)
                    Self.bind($0, 2, event.kind.rawValue)
                    Self.bind($0, 3, event.app)
                    Self.bind($0, 4, event.session)
                    Self.bind($0, 5, event.proposed)
                })
            }
            try Self.exec(db, "COMMIT")
        } catch {
            try? Self.exec(db, "ROLLBACK")
            throw error
        }
    }

    /// Oldest first. Lines of a kind this version does not know are left out.
    public func events(since date: Date = .distantPast, limit: Int = 10_000) throws -> [UsageEvent] {
        var result = [UsageEvent]()
        try Self.query(db, "SELECT at, kind, app, session, proposed FROM events WHERE at >= ? ORDER BY at, id LIMIT ?", bind: {
            sqlite3_bind_double($0, 1, date.timeIntervalSince1970)
            sqlite3_bind_int64($0, 2, Int64(limit))
        }, row: { row in
            func text(_ column: Int32) -> String? { sqlite3_column_text(row, column).map { String(cString: $0) } }
            guard let kind = text(1).flatMap(UsageEvent.Kind.init(rawValue:)) else { return }
            result.append(UsageEvent(kind, at: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
                                     app: text(2), session: text(3), proposed: text(4)))
        })
        return result
    }

    /// When the history was last switched on at or before `date`. From there on
    /// its lines say what was open and in front, which a later line alone does not.
    public func started(before date: Date) throws -> Date? {
        var found: Date?
        try Self.query(db, "SELECT MAX(at) FROM events WHERE kind = ? AND at <= ?", bind: {
            Self.bind($0, 1, UsageEvent.Kind.recordingStarted.rawValue)
            sqlite3_bind_double($0, 2, date.timeIntervalSince1970)
        }, row: { row in
            if sqlite3_column_type(row, 0) != SQLITE_NULL {
                found = Date(timeIntervalSince1970: sqlite3_column_double(row, 0))
            }
        })
        return found
    }

    public func summary() throws -> (count: Int, first: Date?) {
        var count = 0
        var first: Date?
        try Self.query(db, "SELECT COUNT(*), MIN(at) FROM events", row: { row in
            count = Int(sqlite3_column_int64(row, 0))
            if sqlite3_column_type(row, 1) != SQLITE_NULL {
                first = Date(timeIntervalSince1970: sqlite3_column_double(row, 1))
            }
        })
        return (count, first)
    }

    public func prune(now: Date = Date()) throws {
        try Self.query(db, "DELETE FROM events WHERE at < ?", bind: {
            sqlite3_bind_double($0, 1, now.timeIntervalSince1970 - self.retention)
        })
        try Self.query(db, "DELETE FROM events WHERE id <= (SELECT MAX(id) FROM events) - ?", bind: {
            sqlite3_bind_int64($0, 1, Int64(self.limit))
        })
    }

    /// Deletes the history together with SQLite's journal files. Release the store first.
    public static func erase(_ file: URL) throws {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] where (try? fm.attributesOfItem(atPath: file.path + suffix)) != nil {
            try fm.removeItem(atPath: file.path + suffix)
        }
    }
}
