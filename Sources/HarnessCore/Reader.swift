import Foundation
import SQLite3

typealias Object = [String: Any]

enum ReadError: Error { case sqlite(Int32) }

extension ReadOnlyQuery {
    /// Runs `sql(true)`, which also asks for what names a session, and falls
    /// back to `sql(false)` for good when the index turns out to have no such
    /// columns. An older or newer client must not lose its status over a name.
    static func rows(_ file: URL, named: Bool, scan: inout Scan, _ sql: (Bool) -> String) throws -> [[String]] {
        guard named, !scan.nameless else { return try rows(file, sql(false)) }
        do {
            return try rows(file, sql(true))
        } catch ReadError.sqlite(SQLITE_ERROR) {
            scan.nameless = true
            return try rows(file, sql(false))
        }
    }
}

/// The app reads selected metadata locally. Database handles never outlive a poll.
struct ReadOnlyQuery {
    static func rows(_ file: URL, _ sql: String) throws -> [[String]] {
        // Some apps close the last WAL connection between turns. With no sidecars
        // SQLite can then fail a read-only prepare (SQLITE_CANTOPEN on macOS).
        // Use one short snapshot only while the closed file remains unchanged.
        let fm = FileManager.default
        func noJournal() -> Bool {
            !fm.fileExists(atPath: file.path + "-wal") && !fm.fileExists(atPath: file.path + "-journal")
        }
        func stamp() -> [Double]? {
            guard let attributes = try? fm.attributesOfItem(atPath:file.path),
                  let date = attributes[.modificationDate] as? Date,
                  let bytes = attributes[.size] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
            return [date.timeIntervalSince1970, bytes.doubleValue, inode.doubleValue]
        }
        let baseline = noJournal() ? stamp() : nil
        let filename = baseline == nil ? file.path : file.absoluteString + "?mode=ro&immutable=1"
        var handle: OpaquePointer?
        let resultCode = sqlite3_open_v2(filename, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, nil)
        guard resultCode == SQLITE_OK else {
            sqlite3_close(handle)
            throw ReadError.sqlite(resultCode)
        }
        defer { sqlite3_close(handle) }
        sqlite3_busy_timeout(handle, 120)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ReadError.sqlite(sqlite3_errcode(handle))
        }
        defer { sqlite3_finalize(statement) }
        var result: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE:
                if let baseline, !noJournal() || stamp() != baseline { throw ReadError.sqlite(SQLITE_BUSY) }
                return result
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
                })
            default: throw ReadError.sqlite(sqlite3_errcode(handle))
            }
        }
    }
}

/// Confined to the monitor's serial queue. What leaves this object: counts and
/// the limits a client wrote down, with `keepsUsage` the moments at which
/// sessions changed and their identifiers, and with `keepsBriefs` the sessions
/// that wait and what was read about them.
public final class Monitor {
    private let home: URL
    private let start: Date
    private var scans = [Source: Scan]()
    private var trackers = [Source: Tracker]()
    private var seen = [Source: Set<String>]()
    private var hooks = [Source: [String: LiveEvent]]()
    private var focused: Source?
    private var usage = [UsageEvent]()
    private var quotas = [Source: Quota]()
    /// While off, turn changes are dropped as soon as they are noticed.
    public var keepsUsage = false
    /// What hooks said the pending requests are about, by the digest of the session they belong to.
    private var asks = [Source: [String: (ask: Ask, at: Date)]]()
    /// While on, readers take in what each client wrote about its last turn, and
    /// `survey` names the sessions behind the counts. Switching it on reads every
    /// session once more, and switching it off forgets what was read.
    public var keepsBriefs = false {
        didSet {
            guard keepsBriefs != oldValue else { return }
            for source in Source.allCases {
                if keepsBriefs { scans[source]?.stamps = [:] } else { scans[source]?.briefs = [:] }
            }
            if !keepsBriefs { asks = [:] }
        }
    }
    /// While on, a result its client calls finished, with nothing wanted, is
    /// taken off the unread count as soon as that is known.
    public var settlesDone = false
    /// How long a client that decides about requests itself may take over one
    /// before it counts as the user's after all. Codex mostly decides within
    /// seconds and rarely needs more than half a minute.
    static let ownReview: TimeInterval = 40

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, start: Date = Date()) {
        self.home = home
        self.start = start
    }

    public func clear(_ source: Source) { trackers[source]?.clear() }

    public func setFocus(_ source: Source?, at date: Date = Date()) {
        guard source != focused else { return }
        if let previous = focused {
            trackers[previous, default: Tracker(start: start)].clear(through: date)
        }
        focused = source
        if let source { trackers[source]?.clear(through: date) }
    }

    public func record(_ event: HookEvent, at date: Date = Date()) {
        guard event.session.utf8.count == 44, event.source.adapter.hooks != nil else { return }
        if let previous = hooks[event.source]?[event.session],
           previous.date > date || !previous.accepts(event) { return }
        hooks[event.source, default: [:]][event.session] = LiveEvent(event: event, date: date)
    }

    public func resetLiveEvents(_ source: Source) {
        hooks[source] = nil
        asks[source] = nil
    }

    /// What a pending request is about, as the client's hook put it. `session`
    /// is the digest a hook event carries. Kept until the session moves on.
    public func record(_ ask: Ask, source: Source, session: String, at date: Date = Date()) {
        guard keepsBriefs, session.utf8.count == 44, source.adapter.hooks != nil else { return }
        asks[source, default: [:]][session] = (ask, date)
        if asks[source]?.count ?? 0 > 64, let oldest = asks[source]?.min(by: { $0.value.at < $1.value.at }) {
            asks[source]?[oldest.key] = nil
        }
    }

    /// Takes the given results off the unread count, as if they had been seen.
    public func settle(_ source: Source, _ sessions: [String]) {
        trackers[source]?.settle(sessions)
    }

    /// Turn changes noticed since the last call.
    public func takeUsage() -> [UsageEvent] {
        defer { usage = [] }
        return usage
    }

    private func mappedEvents(_ source: Source, now: Date) -> [String: LiveEvent] {
        guard var pending = hooks[source], !pending.isEmpty else { return [:] }
        var result = [String: LiveEvent]()
        var matched = Set<String>()
        for (id, keys) in scans[source]?.keys ?? [:] {
            for key in keys {
                guard let event = pending[key], now.timeIntervalSince(event.date) < 12 * 3600 else { continue }
                matched.insert(key)
                if (result[id]?.date ?? .distantPast) < event.date { result[id] = event }
            }
        }
        // Ignore CLI sessions. Allow time for the desktop index to catch up.
        pending = pending.filter { matched.contains($0.key) || now.timeIntervalSince($0.value.date) < 30 }
        hooks[source] = pending
        for (id, event) in result { result[id] = weigh(event, scans[source], id, now: now) }
        return result
    }

    /// A hook reports every request for leave, also one its client goes on to
    /// decide about itself, and no hook reports the decision. Where the client's
    /// files tell, a request counts only while it may be waiting for the user.
    private func weigh(_ event: LiveEvent, _ scan: Scan?, _ id: String, now: Date) -> LiveEvent {
        guard event.state == .approval else { return event }
        if let decided = scan?.decided[id], decided > event.date {
            return LiveEvent(event: event.event, date: decided, goesOn: true)
        }
        let own = scan?.selfReviewed[id] == true && now.timeIntervalSince(event.date) < Self.ownReview
        return own ? LiveEvent(event: event.event, date: event.date, goesOn: true) : event
    }

    /// The sessions whose hooks last reported a request for leave, and since when.
    private func requests(_ source: Source, _ keys: [String: Set<String>]) -> [String: Date] {
        guard let heard = hooks[source], !heard.isEmpty else { return [:] }
        return keys.compactMapValues { keys in
            keys.compactMap { heard[$0] }.max { $0.date < $1.date }.flatMap { $0.state == .approval ? $0.date : nil }
        }
    }

    /// One look at a client: the counts, and with `keepsBriefs` the sessions behind them.
    public struct Survey: Sendable {
        public var report = Report()
        /// What the client's sessions are doing, also while it is in front and
        /// `report` stays blank. A result that arrives in front of the user is not unread.
        public var work = Report()
        public var pending = [Pending]()
        /// Results that were taken off the count in this look because their client called them finished.
        public var settled = [Pending]()
    }

    public func poll(_ source: Source) -> Report { survey(source).report }

    public func survey(_ source: Source, now: Date = Date()) -> Survey {
        var available = false
        do {
            let observations = try read(source)
            seen[source, default: []].formUnion(observations.map(\.id))
            trackers[source, default: Tracker(start: start)].update(observations)
            available = true
        } catch {
            // An atomic replacement or busy db must never generate a new event or clear unread items.
            #if DEBUG
            print("Read error", source.label, (error as NSError).code)
            #endif
        }
        let events = mappedEvents(source, now: now)
        // Muting the app in front hides its counts. Its history is kept all the same.
        let changes = trackers[source]?.changes(events, now: now) ?? []
        if keepsUsage {
            usage += changes.map { UsageEvent($0.kind, at: $0.at, app: source.rawValue, session: $0.session) }
        }
        // Read sessions and hooks even while muted. On focus loss setFocus
        // consumes the viewed results and leaves unresolved requests intact.
        var survey = Survey()
        survey.work = trackers[source]?.activity(events, now: now) ?? Report()
        if source == focused { survey.work.count = 0 }
        if source != focused, trackers[source] != nil {
            if keepsBriefs {
                var items = named(source, events, now: now)
                if settlesDone {
                    survey.settled = items.filter { $0.weight == .done }
                    trackers[source]?.settle(survey.settled.map(\.session))
                    items.removeAll { $0.weight == .done }
                }
                survey.pending = items
            }
            survey.report = trackers[source]?.activity(events, now: now) ?? Report()
        }
        survey.report.available = available
        survey.report.sessions = seen[source]?.count ?? 0
        survey.work.available = available
        survey.work.sessions = survey.report.sessions
        return survey
    }

    /// The sessions that wait for the user, with what is known about each.
    private func named(_ source: Source, _ events: [String: LiveEvent], now: Date) -> [Pending] {
        let scan = scans[source]
        var waiting = Set<String>()
        let items = (trackers[source]?.pending(events) ?? []).map { found -> Pending in
            var item = Pending(source, session: found.id, found.kind, since: found.since)
            // Only a result is told in the client's words. A request keeps the session's name.
            let brief = scan?.briefs[found.id]
            item.brief = found.kind == .result ? brief : brief.map { Brief(title: $0.title, folder: $0.folder) }
            if found.kind == .approval {
                let keys = scan?.keys[found.id] ?? []
                waiting.formUnion(keys)
                item.ask = keys.compactMap { asks[source]?[$0] }.max { $0.at < $1.at }?.ask
            }
            return item
        }
        // A request is forgotten once its session no longer waits for leave. One
        // that just came in may belong to a session the client has not listed yet,
        // or turn out to be the user's only when the client has not decided itself.
        if let kept = asks[source]?.filter({ waiting.contains($0.key) || now.timeIntervalSince($0.value.at) < Self.ownReview + 5 }) {
            asks[source] = kept.isEmpty ? nil : kept
        }
        return items
    }

    /// What the client last wrote down about its limits, or nil when it keeps
    /// no such record on this Mac. A file that cannot be read changes nothing.
    public func quota(_ source: Source) -> Quota? {
        var scan = scans[source] ?? Scan(home: home, start: start)
        defer { scans[source] = scan }
        if let found = try? source.adapter.quota(&scan), found.asOf >= quotas[source]?.asOf ?? .distantPast {
            quotas[source] = found
        }
        return quotas[source]
    }

    private func read(_ source: Source) throws -> [Snapshot] {
        var scan = scans[source] ?? Scan(home: home, start: start)
        defer { scans[source] = scan }
        scan.listed = nil
        scan.reads = keepsBriefs
        scan.requests = requests(source, scan.keys)
        let found = try source.adapter.sessions(&scan)
        if let listed = scan.listed {
            trackers[source]?.retainSessions(listed)
            scan.keys = scan.keys.filter { listed.contains($0.key) }
            scan.briefs = scan.briefs.filter { listed.contains($0.key) }
            scan.decided = scan.decided.filter { listed.contains($0.key) }
            scan.selfReviewed = scan.selfReviewed.filter { listed.contains($0.key) }
        }
        return found
    }
}
